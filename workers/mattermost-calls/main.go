// A single Mattermost Calls peer, owned by the Hub port process. Stdout is
// exclusively framed media protocol; errors are reported by exit status.
package main

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"os"
	"os/exec"
	"time"

	"github.com/pion/webrtc/v4"
)

func main() {
	if run(os.Stdin, os.Stdout) != nil {
		os.Exit(1)
	}
}

func run(input io.Reader, output io.Writer) error {
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Minute)
	defer cancel()
	frames := make(chan []byte, 1)
	go func() {
		defer cancel()
		for {
			b, err := readFrame(input)
			if err != nil {
				return
			}
			if b[0] == 'Q' {
				return
			}
			select {
			case frames <- b:
			case <-ctx.Done():
				return
			}
		}
	}()
	var j joinRequest
	start := time.NewTimer(5 * time.Second)
	defer start.Stop()
	select {
	case b := <-frames:
		if b[0] != 'J' || len(b) > 8192 || json.Unmarshal(b[1:], &j) != nil || !j.valid() {
			return errors.New("invalid start")
		}
	case <-start.C:
		return errors.New("missing start")
	case <-ctx.Done():
		return ctx.Err()
	}
	if _, err := exec.LookPath("ffmpeg"); err != nil {
		return err
	}
	outgoing := make(chan []byte, 4)
	go func() {
		defer cancel()
		for {
			select {
			case b := <-outgoing:
				if writeFrame(output, b) != nil {
					return
				}
			case <-ctx.Done():
				return
			}
		}
	}()
	return join(ctx, j, frames, outgoing, webrtc.NewPeerConnection)
}

func join(ctx context.Context, j joinRequest, frames <-chan []byte, output chan<- []byte, newPeer func(webrtc.Configuration) (*webrtc.PeerConnection, error)) error {
	live, cancel := context.WithCancel(ctx)
	defer cancel()
	handshake, stop := context.WithTimeout(live, 18*time.Second)
	defer stop()
	ws, err := connectSocket(handshake, j)
	if err != nil {
		return err
	}
	defer ws.conn.CloseNow()
	hello, err := ws.await(handshake, "hello", "")
	if err != nil {
		return err
	}
	id := hello.Data.Connection
	if !identifier(id) {
		return errors.New("invalid websocket session")
	}
	client := callsHTTP()
	admitted, err := preflight(handshake, client, j)
	if err != nil {
		return err
	}
	if err = ws.call(handshake, "join", admitted.joinData(j.Room)); err != nil {
		return err
	}
	defer func() {
		deadline, cancel := context.WithTimeout(context.Background(), 500*time.Millisecond)
		defer cancel()
		_ = ws.call(deadline, "leave", nil)
	}()
	if _, err = ws.await(handshake, callsAction+"join", id); err != nil {
		return err
	}
	if !admitted.joined(handshake, client, j, id) {
		return errors.New("joined call did not match roster")
	}
	peer, err := newPeer(webrtc.Configuration{ICEServers: admitted.ice})
	if err != nil {
		return err
	}
	defer peer.Close()
	// Calls waits for this channel before offering speaker tracks. SDP
	// continues to use the WebSocket, not the data channel.
	dc, err := peer.CreateDataChannel("calls-dc", nil)
	if err != nil {
		return err
	}
	updates := make(chan struct{}, 1)
	changed := func() {
		select {
		case updates <- struct{}{}:
		default:
		}
	}
	dc.OnOpen(changed)
	dc.OnClose(cancel)
	dc.OnError(func(error) { cancel() })
	peer.OnConnectionStateChange(func(state webrtc.PeerConnectionState) {
		switch state {
		case webrtc.PeerConnectionStateConnected:
			changed()
		case webrtc.PeerConnectionStateFailed, webrtc.PeerConnectionStateClosed:
			cancel()
		}
	})
	capture := capture{tracks: make(map[string]*segment), output: output}
	peer.OnTrack(func(track *webrtc.TrackRemote, _ *webrtc.RTPReceiver) { capture.read(live, track) })
	track, err := webrtc.NewTrackLocalStaticSample(webrtc.RTPCodecCapability{MimeType: webrtc.MimeTypeOpus, ClockRate: 48000, Channels: 2}, "microphone", "kumonren")
	if err != nil {
		return err
	}
	sender, err := peer.AddTrack(track)
	if err != nil {
		return err
	}
	go func() {
		var b [1500]byte
		for {
			if _, _, err := sender.Read(b[:]); err != nil {
				return
			}
		}
	}()
	offer, err := peer.CreateOffer(nil)
	if err != nil {
		return err
	}
	if err = ws.description(handshake, peer, offer); err != nil {
		return err
	}
	// A signaling, server, or peer failure ends this call; never reconnect or
	// join again without a new written request from the Hub.
	go func() {
		defer cancel()
		var state negotiation
		for {
			ev, err := ws.read(live)
			if err != nil {
				return
			}
			if ev.Data.Target == id {
				if ev.Event == callsAction+"error" {
					return
				}
				if ev.Event == callsAction+"signal" && state.signal(live, ws, peer, ev.Data.Signal) != nil {
					return
				}
			}
			if ev.Broadcast.Channel == j.Room {
				if ev.Event == callsAction+"call_end" {
					return
				}
				if ev.Event == callsAction+"user_left" {
					if ev.Data.Session == id {
						return
					}
					capture.revoke(ev.Data.Session)
				}
			}
		}
	}()
	for peer.ConnectionState() != webrtc.PeerConnectionStateConnected || dc.ReadyState() != webrtc.DataChannelStateOpen {
		select {
		case <-updates:
		case <-handshake.Done():
			return handshake.Err()
		}
	}
	if err := handshake.Err(); err != nil {
		return err
	}
	select {
	case output <- append([]byte{'R'}, id...):
	case <-live.Done():
		return live.Err()
	}
	return mediaLoop(live, ws, peer, &capture, track, frames, output)
}

func mediaLoop(ctx context.Context, ws *socket, peer *webrtc.PeerConnection, c *capture, track *webrtc.TrackLocalStaticSample, frames <-chan []byte, output chan<- []byte) error {
	tick := time.NewTicker(100 * time.Millisecond)
	defer tick.Stop()
	ping := time.NewTicker(12 * time.Second)
	defer ping.Stop()
	expires := time.NewTimer(8 * time.Second)
	defer expires.Stop()
	done := make(chan error, 1)
	var playback context.CancelFunc
	var speaker string
	defer func() {
		if playback != nil {
			playback()
		}
	}()
	for {
		select {
		case <-ctx.Done():
			return nil
		case <-expires.C:
			return errors.New("roster lease expired")
		case now := <-tick.C:
			if playback != nil && !c.authorized(speaker) {
				return errors.New("playback authorization changed")
			}
			state := peer.ConnectionState()
			if state == webrtc.PeerConnectionStateFailed || state == webrtc.PeerConnectionStateClosed || state == webrtc.PeerConnectionStateDisconnected {
				return errors.New("peer disconnected")
			}
			c.tick(now)
		case <-ping.C:
			deadline, cancel := context.WithTimeout(ctx, 3*time.Second)
			err := ws.conn.Ping(deadline)
			cancel()
			if err != nil {
				return err
			}
		case b := <-frames:
			switch b[0] {
			case 'P':
				var allowed []string
				if len(b) > 2048 || json.Unmarshal(b[1:], &allowed) != nil || len(allowed) > 32 {
					return errors.New("invalid roster lease")
				}
				c.permit(allowed)
				expires.Reset(5 * time.Second)
			case 'S':
				if playback != nil || len(b) < 28 || !identifier(string(b[1:27])) {
					return errors.New("invalid playback frame")
				}
				speaker = string(b[1:27])
				if !c.authorized(speaker) {
					select {
					case output <- []byte{'D'}:
					case <-ctx.Done():
						return nil
					}
					continue
				}
				c.playback(true)
				if err := ws.call(ctx, "unmute", nil); err != nil {
					return err
				}
				playback = startPlayback(ctx, b[27:], track, done)
			default:
				return errors.New("invalid command")
			}
		case err := <-done:
			playback()
			playback = nil
			c.playback(false)
			if err != nil {
				return err
			}
			if err = ws.call(ctx, "mute", nil); err != nil {
				return err
			}
			select {
			case output <- []byte{'D'}:
			case <-ctx.Done():
				return nil
			}
		}
	}
}

func startPlayback(ctx context.Context, mp3 []byte, track *webrtc.TrackLocalStaticSample, done chan<- error) context.CancelFunc {
	playing, cancel := context.WithCancel(ctx)
	go func() {
		defer cancel()
		done <- play(playing, mp3, track)
	}()
	return cancel
}
