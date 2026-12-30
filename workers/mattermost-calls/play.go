package main

import (
	"bufio"
	"bytes"
	"context"
	"errors"
	"io"
	"os/exec"
	"time"

	"github.com/pion/webrtc/v4"
	"github.com/pion/webrtc/v4/pkg/media"
)

const frameDuration = 20 * time.Millisecond

// ffmpeg creates a bounded, in-memory Ogg stream of 20 ms Opus packets.
func decodeAnswer(ctx context.Context, sound []byte, maxPackets int) ([][]byte, error) {
	ctx, cancel := context.WithTimeout(ctx, 4*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, "ffmpeg", "-nostdin", "-loglevel", "quiet", "-xerror", "-f", "mp3", "-i", "pipe:0", "-vn", "-t", "31", "-ac", "1", "-c:a", "libopus", "-frame_duration", "20", "-f", "ogg", "pipe:1")
	cmd.Stdin = bytes.NewReader(sound)
	pipe, err := cmd.StdoutPipe()
	if err != nil {
		return nil, err
	}
	if err = cmd.Start(); err != nil {
		return nil, err
	}
	var packets [][]byte
	err = opusPackets(bufio.NewReader(pipe), func(packet []byte) error {
		if len(packets) == maxPackets || len(packet) > 1275 {
			return errors.New("answer exceeds playback limit")
		}
		packets = append(packets, bytes.Clone(packet))
		return nil
	})
	if err != nil {
		cancel()
		_ = cmd.Wait()
		return nil, err
	}
	if err = cmd.Wait(); err != nil {
		return nil, err
	}
	return packets, nil
}

func play(ctx context.Context, sound []byte, track *webrtc.TrackLocalStaticSample) error {
	packets, err := decodeAnswer(ctx, sound, 1500)
	if err != nil {
		// Do not play part of an answer or quit a call because synthesis failed.
		return ctx.Err()
	}
	tick := time.NewTicker(frameDuration)
	defer tick.Stop()
	for _, packet := range packets {
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-tick.C:
		}
		if err := ctx.Err(); err != nil {
			return err
		}
		if err := track.WriteSample(media.Sample{Data: packet, Duration: frameDuration}); err != nil {
			return err
		}
	}
	return nil
}

func opusPackets(r io.Reader, write func([]byte) error) error {
	var header [27]byte
	var sizes [255]byte
	var packet [8192]byte
	n, index := 0, 0
	for {
		if _, err := io.ReadFull(r, header[:]); err != nil {
			if err == io.EOF && n == 0 && index > 2 {
				return nil
			}
			return err
		}
		if string(header[:4]) != "OggS" || header[4] != 0 {
			return errors.New("invalid Ogg page")
		}
		lacing := sizes[:int(header[26])]
		if _, err := io.ReadFull(r, lacing); err != nil {
			return err
		}
		for _, size := range lacing {
			end := n + int(size)
			if end > len(packet) {
				return errors.New("large Ogg packet")
			}
			if _, err := io.ReadFull(r, packet[n:end]); err != nil {
				return err
			}
			n = end
			if size == 255 {
				continue
			}
			switch index {
			case 0:
				if !bytes.HasPrefix(packet[:n], []byte("OpusHead")) {
					return errors.New("not Opus")
				}
			case 1:
				if !bytes.HasPrefix(packet[:n], []byte("OpusTags")) {
					return errors.New("missing Opus tags")
				}
			default:
				if n == 0 {
					return errors.New("empty Opus packet")
				}
				if err := write(packet[:n]); err != nil {
					return err
				}
			}
			index++
			n = 0
		}
	}
}
