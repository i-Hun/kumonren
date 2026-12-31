package main

import (
	"bytes"
	"compress/zlib"
	"context"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"syscall"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/pion/webrtc/v4"
	"github.com/vmihailenco/msgpack/v5"
)

const aliceSession = "abcdefghijklmnopqrstuvwxyz"
const bobSession = "zyxwvutsrqponmlkjihgfedcba"

func TestCallsWire(t *testing.T) {
	offer := webrtc.SessionDescription{Type: webrtc.SDPTypeOffer, SDP: "v=0\r\n"}
	frame, err := packSDP(3, offer)
	if err != nil {
		t.Fatal(err)
	}
	var message struct {
		Action string            `msgpack:"action"`
		Seq    int               `msgpack:"seq"`
		Data   map[string][]byte `msgpack:"data"`
	}
	if err := msgpack.Unmarshal(frame, &message); err != nil {
		t.Fatal(err)
	}
	if message.Action != "custom_com.mattermost.calls_sdp" || message.Seq != 3 {
		t.Fatalf("unexpected envelope: %s %d", message.Action, message.Seq)
	}
	body, err := zlib.NewReader(bytes.NewReader(message.Data["data"]))
	if err != nil {
		t.Fatal(err)
	}
	defer body.Close()
	var got webrtc.SessionDescription
	if err := json.NewDecoder(body).Decode(&got); err != nil || got != offer {
		t.Fatalf("got %+v, %v", got, err)
	}
}

func TestSourcesAndPauseSegmentation(t *testing.T) {
	now := time.Now()
	allowed := map[string]bool{aliceSession: true, bobSession: true}
	check := func(id, stream, want string) {
		t.Helper()
		if got := voiceSession(id, stream, allowed); got != want {
			t.Errorf("session %q, want %q", got, want)
		}
	}
	check("voice_"+aliceSession+"_abcdefgh", aliceSession, aliceSession)
	check("voice_"+bobSession+"_87654321", bobSession, bobSession)
	check("voice_"+aliceSession+"_abcdefgh", bobSession, "")
	check("screen-audio_"+aliceSession+"_abcdefgh", aliceSession, "")
	delete(allowed, bobSession)
	check("voice_"+bobSession+"_87654321", bobSession, "")

	var alice, bob segment
	for range 800 {
		alice.add(now, []int16{3000, 4000, 3000, 4000})
		bob.add(now, []int16{-3000, -4000, -3000, -4000})
	}
	if b := alice.take(now.Add(100 * time.Millisecond)); len(b) != 0 {
		t.Fatal("split before pause")
	}
	for _, sample := range []struct {
		s     *segment
		first int16
	}{{&alice, 3000}, {&bob, -3000}} {
		b := sample.s.take(now.Add(time.Second))
		if len(b) != 6444 || string(b[:4]) != "RIFF" || int16(binary.LittleEndian.Uint16(b[44:])) != sample.first {
			t.Fatal("invalid or mixed recording")
		}
	}
}

func TestPlaybackRevocationKeepsMediaLoop(t *testing.T) {
	ffmpeg, err := exec.LookPath("ffmpeg")
	if err != nil {
		t.Skip("requires ffmpeg")
	}
	for _, source := range []string{"lease", "server departure"} {
		t.Run(source, func(t *testing.T) {
			ctx, cancel := context.WithTimeout(context.Background(), 4*time.Second)
			defer cancel()
			actions := make(chan string, 4)
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				conn, err := websocket.Accept(w, r, nil)
				if err != nil {
					t.Error(err)
					return
				}
				defer conn.CloseNow()
				for {
					_, b, err := conn.Read(ctx)
					if err != nil {
						return
					}
					var message struct{ Action string }
					if err := json.Unmarshal(b, &message); err != nil {
						t.Error(err)
						return
					}
					select {
					case actions <- message.Action:
					case <-ctx.Done():
						return
					}
				}
			}))
			defer server.Close()
			conn, _, err := websocket.Dial(ctx, "ws"+strings.TrimPrefix(server.URL, "http"), nil)
			if err != nil {
				t.Fatal(err)
			}
			defer conn.CloseNow()
			var settings webrtc.SettingEngine
			settings.SetIncludeLoopbackCandidate(true)
			settings.SetIPFilter(net.IP.IsLoopback)
			settings.SetNetworkTypes([]webrtc.NetworkType{webrtc.NetworkTypeUDP4})
			rtc := webrtc.NewAPI(webrtc.WithSettingEngine(settings))
			peer, err := rtc.NewPeerConnection(webrtc.Configuration{})
			if err != nil {
				t.Fatal(err)
			}
			defer peer.Close()
			listener, err := rtc.NewPeerConnection(webrtc.Configuration{})
			if err != nil {
				t.Fatal(err)
			}
			defer listener.Close()
			heard := make(chan struct{}, 1)
			listener.OnTrack(func(remote *webrtc.TrackRemote, _ *webrtc.RTPReceiver) {
				if _, _, err := remote.ReadRTP(); err == nil {
					heard <- struct{}{}
				}
			})
			track, err := webrtc.NewTrackLocalStaticSample(webrtc.RTPCodecCapability{MimeType: webrtc.MimeTypeOpus, ClockRate: 48000, Channels: 2}, "mic", "worker")
			if err != nil {
				t.Fatal(err)
			}
			if _, err := peer.AddTrack(track); err != nil {
				t.Fatal(err)
			}
			offer, err := peer.CreateOffer(nil)
			if err != nil {
				t.Fatal(err)
			}
			transferDescription(t, ctx, peer, listener, offer)
			answer, err := listener.CreateAnswer(nil)
			if err != nil {
				t.Fatal(err)
			}
			transferDescription(t, ctx, listener, peer, answer)
			first := tone(t, ctx, ffmpeg, "6")
			second := tone(t, ctx, ffmpeg, "0.2")
			frames, output := make(chan []byte, 2), make(chan []byte, 4)
			capture := capture{output: output}
			done := make(chan error, 1)
			go func() { done <- mediaLoop(ctx, &socket{conn: conn}, peer, &capture, track, frames, output) }()
			expectAction := func(action string) {
				t.Helper()
				select {
				case got := <-actions:
					if got != callsAction+action {
						t.Fatalf("got %s, want %s", got, action)
					}
				case err := <-done:
					t.Fatalf("room ended instead of sending %s: %v", action, err)
				case <-ctx.Done():
					t.Fatalf("no %s", action)
				}
			}
			expectPlayed := func() {
				t.Helper()
				if got := nextMediaFrame(t, ctx, output); string(got) != "D" {
					t.Fatalf("wanted playback acknowledgment, got %q", got)
				}
			}

			frames <- []byte(`P["` + aliceSession + `","` + bobSession + `"]`)
			frames <- append([]byte("S"+aliceSession), first...)
			expectAction("unmute")
			select {
			case <-heard:
			case <-ctx.Done():
				t.Fatal("first playback never reached the peer")
			}
			if source == "lease" {
				frames <- []byte(`P["` + bobSession + `"]`)
			} else {
				capture.revoke(aliceSession)
			}
			expectAction("mute")
			expectPlayed()
			frames <- append([]byte("S"+bobSession), second...)
			expectAction("unmute")
			expectAction("mute")
			expectPlayed()

			cancel()
			if err := <-done; err != nil {
				t.Fatal(err)
			}
			select {
			case got := <-output:
				t.Fatalf("extra playback acknowledgment: %q", got)
			default:
			}
		})
	}
}

func TestCanceledPlaybackReapsFFmpeg(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("PATH", dir)
	t.Setenv("PLAYBACK_PID_FILE", filepath.Join(dir, "pid"))
	if err := os.WriteFile(filepath.Join(dir, "ffmpeg"), []byte("#!/bin/sh\nprintf '%s\\n' \"$$\" > \"$PLAYBACK_PID_FILE\"\nexec /bin/sleep 30\n"), 0700); err != nil {
		t.Fatal(err)
	}
	ctx, stop := context.WithTimeout(context.Background(), 2*time.Second)
	defer stop()
	done := make(chan error, 1)
	playing, cancel := context.WithCancel(ctx)
	defer cancel()
	startPlayback(playing, []byte("sound"), nil, done)
	var pid int
	for pid == 0 && ctx.Err() == nil {
		b, err := os.ReadFile(filepath.Join(dir, "pid"))
		if err == nil {
			pid, _ = strconv.Atoi(strings.TrimSpace(string(b)))
		}
		if pid == 0 {
			time.Sleep(5 * time.Millisecond)
		}
	}
	if pid == 0 {
		t.Fatal("ffmpeg did not start")
	}
	cancel()
	select {
	case err := <-done:
		if !errors.Is(err, context.Canceled) {
			t.Fatalf("ffmpeg cancellation returned %v", err)
		}
		if err := syscall.Kill(pid, 0); !errors.Is(err, syscall.ESRCH) {
			t.Fatalf("ffmpeg was not reaped: %v", err)
		}
	case <-ctx.Done():
		t.Fatal("canceled playback did not finish")
	}
}

func TestCompleteMP3OrNoPlayback(t *testing.T) {
	ffmpeg, err := exec.LookPath("ffmpeg")
	if err != nil {
		t.Skip("requires ffmpeg")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	packets, err := decodeAnswer(ctx, tone(t, ctx, ffmpeg, "0.2"), 40)
	if err != nil || len(packets) < 10 {
		t.Fatalf("no complete conversion: %d packets, %v", len(packets), err)
	}
	if got, err := decodeAnswer(ctx, tone(t, ctx, ffmpeg, "1"), 40); err == nil || len(got) != 0 {
		t.Fatal("overlong answer was truncated instead of rejected")
	}
	if got, err := decodeAnswer(ctx, []byte("bad media"), 40); err == nil || len(got) != 0 {
		t.Fatal("malformed answer produced playback")
	}
}

func tone(t *testing.T, ctx context.Context, ffmpeg, seconds string) []byte {
	t.Helper()
	b, err := exec.CommandContext(ctx, ffmpeg, "-nostdin", "-loglevel", "error", "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=16000", "-t", seconds, "-f", "mp3", "pipe:1").Output()
	if err != nil {
		t.Fatal(err)
	}
	return b
}

func TestAnswerAudioReachesThePeer(t *testing.T) {
	ffmpeg, err := exec.LookPath("ffmpeg")
	if err != nil {
		t.Skip("requires ffmpeg")
	}
	for _, side := range []string{"worker offers SDP", "server offers SDP"} {
		t.Run(side, func(t *testing.T) {
			ctx, cancel := context.WithTimeout(context.Background(), 6*time.Second)
			defer cancel()
			var settings webrtc.SettingEngine
			settings.SetIncludeLoopbackCandidate(true)
			settings.SetIPFilter(net.IP.IsLoopback)
			settings.SetNetworkTypes([]webrtc.NetworkType{webrtc.NetworkTypeUDP4})
			rtc := webrtc.NewAPI(webrtc.WithSettingEngine(settings))
			worker, err := rtc.NewPeerConnection(webrtc.Configuration{})
			if err != nil {
				t.Fatal(err)
			}
			defer worker.Close()
			server, err := rtc.NewPeerConnection(webrtc.Configuration{})
			if err != nil {
				t.Fatal(err)
			}
			defer server.Close()
			track, err := webrtc.NewTrackLocalStaticSample(
				webrtc.RTPCodecCapability{MimeType: webrtc.MimeTypeOpus, ClockRate: 48000, Channels: 2},
				"microphone", "worker",
			)
			if err != nil {
				t.Fatal(err)
			}
			if _, err := worker.AddTrack(track); err != nil {
				t.Fatal(err)
			}
			ready := make(chan bool, 1)
			worker.OnConnectionStateChange(func(state webrtc.PeerConnectionState) {
				if state == webrtc.PeerConnectionStateConnected {
					ready <- true
				}
			})
			heard := make(chan int, 1)
			server.OnTrack(func(track *webrtc.TrackRemote, _ *webrtc.RTPReceiver) {
				if packet, _, err := track.ReadRTP(); err == nil {
					heard <- len(packet.Payload)
				}
			})
			offerer, answerer := worker, server
			if side == "server offers SDP" {
				offerer, answerer = server, worker
				if _, err := server.AddTransceiverFromKind(webrtc.RTPCodecTypeAudio, webrtc.RTPTransceiverInit{
					Direction: webrtc.RTPTransceiverDirectionRecvonly,
				}); err != nil {
					t.Fatal(err)
				}
			}
			offer, err := offerer.CreateOffer(nil)
			if err != nil {
				t.Fatal(err)
			}
			transferDescription(t, ctx, offerer, answerer, offer)
			answer, err := answerer.CreateAnswer(nil)
			if err != nil {
				t.Fatal(err)
			}
			transferDescription(t, ctx, answerer, offerer, answer)
			select {
			case <-ready:
			case <-ctx.Done():
				t.Fatal("peers did not connect")
			}
			if err := play(ctx, tone(t, ctx, ffmpeg, "0.2"), track); err != nil {
				t.Fatal(err)
			}
			select {
			case size := <-heard:
				if size == 0 {
					t.Fatal("empty RTP payload")
				}
			case <-ctx.Done():
				t.Fatal("no answer audio arrived")
			}
		})
	}
}

func TestCallsPeerRequiresOpenDataChannel(t *testing.T) {
	ffmpeg, err := exec.LookPath("ffmpeg")
	if err != nil {
		t.Skip("requires ffmpeg")
	}
	for _, acceptChannel := range []bool{true, false} {
		t.Run(fmt.Sprintf("accept=%t", acceptChannel), func(t *testing.T) {
			ctx, cancel := context.WithTimeout(context.Background(), 6*time.Second)
			defer cancel()
			var settings webrtc.SettingEngine
			settings.SetIncludeLoopbackCandidate(true)
			settings.SetIPFilter(net.IP.IsLoopback)
			settings.SetNetworkTypes([]webrtc.NetworkType{webrtc.NetworkTypeUDP4})
			rtc := webrtc.NewAPI(webrtc.WithSettingEngine(settings))
			sfu, err := rtc.NewPeerConnection(webrtc.Configuration{})
			if err != nil {
				t.Fatal(err)
			}
			defer sfu.Close()
			connected := make(chan struct{}, 1)
			sfu.OnConnectionStateChange(func(state webrtc.PeerConnectionState) {
				if state == webrtc.PeerConnectionStateConnected {
					select {
					case connected <- struct{}{}:
					default:
					}
				}
			})
			opened := make(chan *webrtc.DataChannel, 1)
			sfu.OnDataChannel(func(dc *webrtc.DataChannel) {
				if dc.Label() == "calls-dc" {
					dc.OnOpen(func() { opened <- dc })
				}
			})
			answers := make(chan webrtc.SessionDescription, 1)
			signals := make(chan webrtc.SessionDescription, 1)
			fake := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				switch r.URL.Path {
				case "/api/v4/plugins/webapp":
					fmt.Fprint(w, `[{"id":"com.mattermost.calls","version":"1.12.9"}]`)
				case plugin + "/config":
					fmt.Fprint(w, `{"NeedsTURNCredentials":false}`)
				case plugin + "/" + aliceSession:
					fmt.Fprintf(w, `{"channel_id":%q,"enabled":true,"call":{"id":%q,"post_id":%q,"sessions":[{"user_id":%q,"session_id":%q},{"user_id":%q,"session_id":%q}]}}`, aliceSession, aliceSession, bobSession, aliceSession, aliceSession, bobSession, bobSession)
				case "/api/v4/websocket":
					ws, err := websocket.Accept(w, r, nil)
					if err != nil {
						t.Error(err)
						return
					}
					defer ws.CloseNow()
					if err := serveMediaPeer(ctx, ws, sfu, acceptChannel, signals, answers); err != nil && ctx.Err() == nil {
						t.Error(err)
					}
				default:
					w.WriteHeader(404)
				}
			}))
			defer fake.Close()
			// Use only the loopback server's test certificate; production TLS
			// verification and the worker's HTTP/WebSocket clients are unchanged.
			defaultTransport := http.DefaultTransport
			http.DefaultTransport = fake.Client().Transport
			defer func() { http.DefaultTransport = defaultTransport }()

			frames, out := make(chan []byte, 1), make(chan []byte, 4)
			done := make(chan error, 1)
			go func() {
				defer close(done)
				done <- join(ctx, joinRequest{URL: fake.URL, Token: "fixture", Room: aliceSession, Call: aliceSession, Requester: aliceSession}, frames, out, rtc.NewPeerConnection)
			}()
			defer func() {
				cancel()
				select {
				case <-done:
				case <-time.After(time.Second):
					t.Error("worker did not stop")
				}
			}()
			if !acceptChannel {
				select {
				case <-connected:
				case err := <-done:
					t.Fatalf("worker stopped before the audio peer connected: %v", err)
				case <-ctx.Done():
					t.Fatal("the audio peer did not connect")
				}
				select {
				case frame := <-out:
					t.Fatalf("worker reported %c without an open data channel", frame[0])
				case <-time.After(250 * time.Millisecond):
				}
				return
			}

			var dc *webrtc.DataChannel
			select {
			case dc = <-opened:
			case err := <-done:
				t.Fatalf("worker stopped before the SFU opened calls-dc: %v", err)
			case <-ctx.Done():
				t.Fatal("the SFU never opened the worker's calls-dc")
			}
			if got := nextMediaFrame(t, ctx, out); string(got) != "R"+bobSession {
				t.Fatalf("wrong ready frame: %q", got)
			}
			frames <- []byte(`P["` + aliceSession + `"]`)

			// Like Calls, the SFU does not negotiate an outgoing speaker track
			// until the data channel opens. SDP is still exchanged on the socket.
			voice, err := webrtc.NewTrackLocalStaticSample(
				webrtc.RTPCodecCapability{MimeType: webrtc.MimeTypeOpus, ClockRate: 48000, Channels: 2},
				"voice_"+aliceSession+"_abcdefgh", aliceSession,
			)
			if err != nil {
				t.Fatal(err)
			}
			if _, err := sfu.AddTrack(voice); err != nil {
				t.Fatal(err)
			}
			offer, err := sfu.CreateOffer(nil)
			if err != nil {
				t.Fatal(err)
			}
			if err := sfu.SetLocalDescription(offer); err != nil {
				t.Fatal(err)
			}
			signals <- *sfu.LocalDescription()
			select {
			case answer := <-answers:
				if err := sfu.SetRemoteDescription(answer); err != nil {
					t.Fatal(err)
				}
			case <-ctx.Done():
				t.Fatal("no answer to the SFU's audio offer")
			}
			if err := play(ctx, tone(t, ctx, ffmpeg, "0.4"), voice); err != nil {
				t.Fatal(err)
			}
			frame := nextMediaFrame(t, ctx, out)
			if len(frame) <= 71 || string(frame[:27]) != "A"+aliceSession {
				t.Fatal("no recording attributed to the admitted session")
			}
			wav := frame[27:]
			if string(wav[:4]) != "RIFF" || string(wav[8:16]) != "WAVEfmt " ||
				binary.LittleEndian.Uint16(wav[20:]) != 1 || binary.LittleEndian.Uint16(wav[22:]) != 1 ||
				binary.LittleEndian.Uint32(wav[24:]) != 16000 || binary.LittleEndian.Uint16(wav[34:]) != 16 ||
				string(wav[36:40]) != "data" || int(binary.LittleEndian.Uint32(wav[40:])) != len(wav)-44 {
				t.Fatal("recording is not mono 16 kHz signed 16-bit PCM WAV")
			}
			if err := dc.Close(); err != nil {
				t.Fatal(err)
			}
			// Keep the socket and ICE up: a closed data channel must still end the call.
			select {
			case <-done:
			case <-time.After(time.Second):
				t.Fatal("worker stayed in the call after calls-dc closed")
			}
		})
	}
}

func nextMediaFrame(t *testing.T, ctx context.Context, out <-chan []byte) []byte {
	t.Helper()
	select {
	case frame := <-out:
		return frame
	case <-ctx.Done():
		t.Fatal("no frame from worker")
		return nil
	}
}

func serveMediaPeer(ctx context.Context, ws *websocket.Conn, sfu *webrtc.PeerConnection, acceptChannel bool, offers <-chan webrtc.SessionDescription, answers chan<- webrtc.SessionDescription) error {
	send := func(name string, data map[string]string) error {
		body, err := json.Marshal(map[string]any{"event": name, "data": data})
		if err != nil {
			return err
		}
		return ws.Write(ctx, websocket.MessageText, body)
	}
	signal := func(desc webrtc.SessionDescription) error {
		body, err := json.Marshal(desc)
		if err != nil {
			return err
		}
		return send(callsAction+"signal", map[string]string{"connID": bobSession, "data": string(body)})
	}
	readSDP := func() (webrtc.SessionDescription, error) {
		var desc webrtc.SessionDescription
		var message struct {
			Data map[string][]byte `msgpack:"data"`
		}
		kind, body, err := ws.Read(ctx)
		if err != nil {
			return desc, err
		}
		if kind != websocket.MessageBinary || msgpack.Unmarshal(body, &message) != nil {
			return desc, errors.New("expected binary SDP on the WebSocket")
		}
		compressed, err := zlib.NewReader(bytes.NewReader(message.Data["data"]))
		if err != nil {
			return desc, err
		}
		defer compressed.Close()
		err = json.NewDecoder(compressed).Decode(&desc)
		return desc, err
	}
	if err := send("hello", map[string]string{"connection_id": bobSession}); err != nil {
		return err
	}
	if _, _, err := ws.Read(ctx); err != nil {
		return err
	}
	if err := send(callsAction+"join", map[string]string{"connID": bobSession}); err != nil {
		return err
	}
	desc, err := readSDP()
	if err != nil {
		return err
	}
	if err := sfu.SetRemoteDescription(desc); err != nil {
		return err
	}
	answer, err := sfu.CreateAnswer(nil)
	if err != nil {
		return err
	}
	gathered := webrtc.GatheringCompletePromise(sfu)
	if err := sfu.SetLocalDescription(answer); err != nil {
		return err
	}
	select {
	case <-gathered:
	case <-ctx.Done():
		return ctx.Err()
	}
	answer = *sfu.LocalDescription()
	if !acceptChannel {
		app := regexp.MustCompile(`(?m)^m=application [0-9]+ `)
		answer.SDP = app.ReplaceAllString(answer.SDP, "m=application 0 ")
	}
	if err := signal(answer); err != nil {
		return err
	}
	if !acceptChannel {
		_, _, _ = ws.Read(ctx)
		return nil
	}
	select {
	case offer := <-offers:
		if err := signal(offer); err != nil {
			return err
		}
	case <-ctx.Done():
		return ctx.Err()
	}
	desc, err = readSDP()
	if err != nil {
		return err
	}
	answers <- desc
	_, _, _ = ws.Read(ctx)
	return nil
}

func transferDescription(t *testing.T, ctx context.Context, from, to *webrtc.PeerConnection, description webrtc.SessionDescription) {
	t.Helper()
	ready := webrtc.GatheringCompletePromise(from)
	if err := from.SetLocalDescription(description); err != nil {
		t.Fatal(err)
	}
	select {
	case <-ready:
	case <-ctx.Done():
		t.Fatal("ICE did not gather")
	}
	if err := to.SetRemoteDescription(*from.LocalDescription()); err != nil {
		t.Fatal(err)
	}
}

func TestPlaybackAndDepartureDiscardBufferedSpeech(t *testing.T) {
	out := make(chan []byte, 2)
	c := capture{tracks: map[string]*segment{aliceSession: {}, bobSession: {}}, output: out}
	c.permit([]string{aliceSession, bobSession})
	now := time.Now()
	speech := make([]int16, minSpeech)
	for i := range speech {
		speech[i] = 2000
	}
	c.tracks[aliceSession].add(now, speech)
	c.tracks[bobSession].add(now, speech)
	if _, ok := c.beginPlayback(context.Background(), aliceSession); !ok {
		t.Fatal("admitted session could not play")
	}
	c.tick(now.Add(time.Second))
	c.endPlayback()
	c.tick(now.Add(time.Second))
	if len(out) != 0 {
		t.Fatal("pre-playback speech survived playback suppression")
	}

	c.tracks[aliceSession].add(now, speech)
	c.tracks[bobSession].add(now, speech)
	c.revoke(aliceSession)
	c.tick(now.Add(time.Second))
	select {
	case frame := <-out:
		if len(frame) < 27 || string(frame[1:27]) != bobSession {
			t.Fatal("revoked track emitted audio")
		}
	default:
		t.Fatal("remaining speaker's recording was discarded")
	}
	if len(out) != 0 {
		t.Fatal("extra recording after departure")
	}
}

func TestOwnerDisconnectStopsAWorkerThatHasNotJoined(t *testing.T) {
	reader, writer := io.Pipe()
	stopped := make(chan error, 1)
	go func() { stopped <- run(reader, io.Discard) }()
	_ = writer.Close()
	select {
	case <-stopped:
	case <-time.After(time.Second):
		t.Fatal("worker stayed alive after its input closed")
	}
}

func TestFramingRejectsOversizeAndTruncation(t *testing.T) {
	var b bytes.Buffer
	if err := writeFrame(&b, []byte("Q")); err != nil {
		t.Fatal(err)
	}
	frame, err := readFrame(&b)
	if err != nil || string(frame) != "Q" {
		t.Fatal("frame lost")
	}
	if _, err := readFrame(bytes.NewReader([]byte{0, 0, 0, 2, 'Q'})); err != io.ErrUnexpectedEOF {
		t.Fatalf("truncation: %v", err)
	}
	if _, err := readFrame(bytes.NewReader([]byte{255, 255, 255, 255})); err == nil {
		t.Fatal("unbounded frame")
	}
}
