package main

import (
	"bytes"
	"compress/zlib"
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/coder/websocket"
	"github.com/pion/webrtc/v4"
	"github.com/vmihailenco/msgpack/v5"
)

const callsAction = "custom_com.mattermost.calls_"

type socket struct {
	conn *websocket.Conn
	mu   sync.Mutex
	seq  int
}

type event struct {
	Event string
	Data  struct {
		Connection string `json:"connection_id"`
		Target     string `json:"connID"`
		Signal     string `json:"data"`
		Session    string `json:"session_id"`
	}
	Broadcast struct {
		Channel string `json:"channel_id"`
	}
}

func connectSocket(ctx context.Context, j joinRequest) (*socket, error) {
	h := http.Header{}
	h.Set("Authorization", "Bearer "+j.Token)
	conn, reply, err := websocket.Dial(ctx, "wss://"+strings.TrimPrefix(j.URL, "https://")+"/api/v4/websocket", &websocket.DialOptions{HTTPClient: callsHTTP(), HTTPHeader: h})
	if err != nil {
		if reply != nil {
			reply.Body.Close()
		}
		return nil, err
	}
	conn.SetReadLimit(128 << 10)
	return &socket{conn: conn}, nil
}

func (s *socket) send(ctx context.Context, action string, data any) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.seq++
	b, err := json.Marshal(map[string]any{"action": action, "seq": s.seq, "data": data})
	if err != nil {
		return err
	}
	return s.write(ctx, websocket.MessageText, b)
}

func (s *socket) call(ctx context.Context, action string, data any) error {
	return s.send(ctx, callsAction+action, data)
}

func (s *socket) write(ctx context.Context, kind websocket.MessageType, b []byte) error {
	deadline, cancel := context.WithTimeout(ctx, 2*time.Second)
	defer cancel()
	return s.conn.Write(deadline, kind, b)
}

func packSDP(seq int, description webrtc.SessionDescription) ([]byte, error) {
	b, err := json.Marshal(description)
	if err != nil {
		return nil, err
	}
	var compressed bytes.Buffer
	zipper := zlib.NewWriter(&compressed)
	if _, err := zipper.Write(b); err != nil {
		return nil, err
	}
	if err := zipper.Close(); err != nil {
		return nil, err
	}
	return msgpack.Marshal(map[string]any{"action": callsAction + "sdp", "seq": seq, "data": map[string][]byte{"data": compressed.Bytes()}})
}

func (s *socket) description(ctx context.Context, pc *webrtc.PeerConnection, description webrtc.SessionDescription) error {
	// A single SDP includes local ICE (including TURN) instead of flooding
	// the Calls websocket with per-interface trickle candidates.
	gather := webrtc.GatheringCompletePromise(pc)
	if err := pc.SetLocalDescription(description); err != nil {
		return err
	}
	timeout := time.NewTimer(6 * time.Second)
	defer timeout.Stop()
	select {
	case <-gather:
	case <-ctx.Done():
		return ctx.Err()
	case <-timeout.C:
		return errors.New("ICE gathering timeout")
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.seq++
	b, err := packSDP(s.seq, *pc.LocalDescription())
	if err != nil {
		return err
	}
	return s.write(ctx, websocket.MessageBinary, b)
}

func (s *socket) read(ctx context.Context) (event, error) {
	var ev event
	kind, b, err := s.conn.Read(ctx)
	if err != nil {
		return ev, err
	}
	if kind != websocket.MessageText {
		return ev, errors.New("unexpected websocket frame")
	}
	err = json.Unmarshal(b, &ev)
	return ev, err
}

func (s *socket) await(ctx context.Context, name, target string) (event, error) {
	for {
		ev, err := s.read(ctx)
		if err != nil {
			return ev, err
		}
		if ev.Event == name && (target == "" || ev.Data.Target == target) {
			return ev, nil
		}
		if ev.Event == callsAction+"error" && ev.Data.Target == target {
			return ev, errors.New("Calls refused join")
		}
	}
}

type negotiation struct {
	pending []webrtc.ICECandidateInit
}

func (n *negotiation) signal(ctx context.Context, s *socket, pc *webrtc.PeerConnection, body string) error {
	var msg struct {
		Type      string
		SDP       string
		Candidate webrtc.ICECandidateInit
	}
	if err := json.Unmarshal([]byte(body), &msg); err != nil {
		return err
	}
	switch msg.Type {
	case "candidate":
		if msg.Candidate.Candidate == "" {
			return nil
		}
		if pc.RemoteDescription() != nil {
			return pc.AddICECandidate(msg.Candidate)
		}
		if len(n.pending) >= 128 {
			return errors.New("too many initial ICE candidates")
		}
		n.pending = append(n.pending, msg.Candidate)
	case "offer", "answer":
		if msg.SDP == "" {
			return errors.New("empty SDP")
		}
		kind := webrtc.SDPTypeAnswer
		if msg.Type == "offer" {
			kind = webrtc.SDPTypeOffer
		}
		if err := pc.SetRemoteDescription(webrtc.SessionDescription{Type: kind, SDP: msg.SDP}); err != nil {
			return err
		}
		for _, candidate := range n.pending {
			if err := pc.AddICECandidate(candidate); err != nil {
				return err
			}
		}
		n.pending = nil
		if kind == webrtc.SDPTypeOffer {
			answer, err := pc.CreateAnswer(nil)
			if err != nil {
				return err
			}
			return s.description(ctx, pc, answer)
		}
	}
	return nil
}
