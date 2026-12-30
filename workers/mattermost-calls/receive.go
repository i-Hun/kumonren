package main

import (
	"context"
	"encoding/binary"
	"strings"
	"sync"
	"time"

	"github.com/pion/opus"
	"github.com/pion/rtp"
	"github.com/pion/webrtc/v4"
)

const sampleRate = 16000
const maxSamples = 12 * sampleRate
const pause = 650 * time.Millisecond
const minSpeech = sampleRate / 5

func voiceSession(track, stream string, allowed map[string]bool) string {
	prefix := "voice_" + stream + "_"
	if !identifier(stream) || !allowed[stream] || !strings.HasPrefix(track, prefix) || len(track) != len(prefix)+8 {
		return ""
	}
	for _, c := range track[len(prefix):] {
		if (c < 'a' || c > 'z') && (c < '0' || c > '9') {
			return ""
		}
	}
	return stream
}

type segment struct {
	samples []int16
	last    time.Time
	speech  int
}

func (s *segment) add(now time.Time, samples []int16) {
	var sum int64
	for _, sample := range samples {
		v := int64(sample)
		sum += v * v
	}
	voiced := sum >= int64(len(samples))*400*400
	if voiced {
		s.speech += len(samples)
		s.last = now
	}
	if len(s.samples) == 0 && !voiced {
		return
	}
	free := maxSamples - len(s.samples)
	s.samples = append(s.samples, samples[:min(free, len(samples))]...)
}

func (s *segment) take(now time.Time) []byte {
	if len(s.samples) < maxSamples && now.Sub(s.last) < pause {
		return nil
	}
	if s.speech < minSpeech {
		s.clear()
		return nil
	}
	b := make([]byte, 44+len(s.samples)*2)
	copy(b, "RIFF")
	binary.LittleEndian.PutUint32(b[4:], uint32(len(b)-8))
	copy(b[8:], "WAVEfmt ")
	binary.LittleEndian.PutUint32(b[16:], 16)
	binary.LittleEndian.PutUint16(b[20:], 1)
	binary.LittleEndian.PutUint16(b[22:], 1)
	binary.LittleEndian.PutUint32(b[24:], sampleRate)
	binary.LittleEndian.PutUint32(b[28:], 2*sampleRate)
	binary.LittleEndian.PutUint16(b[32:], 2)
	binary.LittleEndian.PutUint16(b[34:], 16)
	copy(b[36:], "data")
	binary.LittleEndian.PutUint32(b[40:], uint32(len(b)-44))
	for i, v := range s.samples {
		binary.LittleEndian.PutUint16(b[44+i*2:], uint16(v))
	}
	s.clear()
	return b
}

func (s *segment) clear() { s.samples = s.samples[:0]; s.last = time.Time{}; s.speech = 0 }

type capture struct {
	mu          sync.Mutex
	allowed     map[string]bool
	until       time.Time
	silentUntil time.Time
	playing     bool
	tracks      map[string]*segment
	output      chan<- []byte
}

func (c *capture) permit(ids []string) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.allowed = make(map[string]bool, len(ids))
	for _, id := range ids {
		if identifier(id) {
			c.allowed[id] = true
		}
	}
	c.until = time.Now().Add(5 * time.Second)
	for id, track := range c.tracks {
		if !c.allowed[id] {
			track.clear()
		}
	}
}

func (c *capture) revoke(id string) {
	c.mu.Lock()
	defer c.mu.Unlock()
	delete(c.allowed, id)
	if track := c.tracks[id]; track != nil {
		track.clear()
	}
}

func (c *capture) playback(on bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.playing = on
	c.silentUntil = time.Now().Add(pause)
	for _, track := range c.tracks {
		track.clear()
	}
}

func (c *capture) audible(now time.Time) bool {
	return now.Before(c.until) && !c.playing && !now.Before(c.silentUntil)
}

func (c *capture) authorized(id string) bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.allowed[id] && time.Now().Before(c.until)
}

func (c *capture) flush(id string, track *segment, now time.Time) {
	if !c.audible(now) || !c.allowed[id] {
		track.clear()
		return
	}
	if b := track.take(now); len(b) != 0 {
		frame := make([]byte, 27+len(b))
		frame[0] = 'A'
		copy(frame[1:], id)
		copy(frame[27:], b)
		select {
		case c.output <- frame:
		default:
		}
	}
}

func (c *capture) tick(now time.Time) {
	c.mu.Lock()
	defer c.mu.Unlock()
	for id, track := range c.tracks {
		c.flush(id, track, now)
	}
}

func (c *capture) read(ctx context.Context, remote *webrtc.TrackRemote) {
	// Drain unknown tracks without decoding or storing them. A track can
	// arrive before the first authenticated roster reaches the worker.
	id := remote.StreamID()
	if remote.Codec().MimeType != webrtc.MimeTypeOpus || voiceSession(remote.ID(), id, map[string]bool{id: true}) == "" {
		return
	}
	c.mu.Lock()
	if len(c.tracks) >= 32 || c.tracks[id] != nil {
		c.mu.Unlock()
		return
	}
	track := &segment{}
	c.tracks[id] = track
	c.mu.Unlock()
	defer func() { c.mu.Lock(); defer c.mu.Unlock(); c.flush(id, track, time.Now()); delete(c.tracks, id) }()
	var decoder opus.Decoder
	var initialized bool
	var pcm [1920]int16
	var packet [2048]byte
	var parsed rtp.Packet
	for ctx.Err() == nil {
		n, _, err := remote.Read(packet[:])
		if err != nil {
			return
		}
		c.mu.Lock()
		now := time.Now()
		if c.audible(now) && c.allowed[id] {
			if !initialized {
				decoder, err = opus.NewDecoderWithOutput(sampleRate, 1)
				initialized = err == nil
			}
			if initialized && parsed.Unmarshal(packet[:n]) == nil {
				if count, err := decoder.DecodeToInt16(parsed.Payload, pcm[:]); err == nil && count > 0 {
					c.flush(id, track, now)
					track.add(now, pcm[:count])
				}
			}
		} else if initialized {
			initialized = false
			track.clear()
		}
		c.mu.Unlock()
	}
}
