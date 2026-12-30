package main

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"time"

	"github.com/pion/webrtc/v4"
)

const pluginID = "com.mattermost.calls"
const plugin = "/plugins/" + pluginID
const denied = "Calls join precondition not met"

type joinRequest struct{ URL, Token, Room, Call, Requester string }

func identifier(s string) bool {
	if len(s) != 26 {
		return false
	}
	for _, c := range s {
		if (c < 'a' || c > 'z') && (c < '0' || c > '9') {
			return false
		}
	}
	return true
}

func (j joinRequest) valid() bool {
	u, err := url.Parse(j.URL)
	return err == nil && u.Scheme == "https" && u.Host != "" && u.User == nil && u.RawQuery == "" && u.Fragment == "" && j.Token != "" && identifier(j.Room) && identifier(j.Call) && identifier(j.Requester)
}

type iceServer struct {
	URLs                 []string
	Username, Credential string
}

type callsConfig struct {
	DefaultEnabled       *bool
	NeedsTURNCredentials *bool
	ICEServersConfigs    []iceServer
}

func callsHTTP() *http.Client {
	return &http.Client{Timeout: 3 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
}

func get(ctx context.Context, client *http.Client, j joinRequest, path string, status int, out any) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, j.URL+path, nil)
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+j.Token)
	reply, err := client.Do(req)
	if err != nil {
		return err
	}
	defer reply.Body.Close()
	if reply.StatusCode != status {
		return errors.New(denied)
	}
	if out == nil {
		return nil
	}
	return json.NewDecoder(io.LimitReader(reply.Body, 256<<10)).Decode(out)
}

type channelState struct {
	ChannelID string `json:"channel_id"`
	Enabled   *bool
	Call      struct {
		ID       string
		PostID   string `json:"post_id"`
		Sessions []struct {
			User    string `json:"user_id"`
			Session string `json:"session_id"`
		}
	}
}

func roster(ctx context.Context, client *http.Client, j joinRequest) (channelState, error) {
	var state channelState
	err := get(ctx, client, j, plugin+"/"+j.Room, http.StatusOK, &state)
	if err == nil && (state.ChannelID != j.Room || state.Call.ID != j.Call) {
		err = errors.New(denied)
	}
	return state, err
}

var stableV1 = regexp.MustCompile(`^1\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$`)

func supportsAnswerOnly(ctx context.Context, client *http.Client, j joinRequest) bool {
	var active []struct{ ID, Version string }
	if get(ctx, client, j, "/api/v4/plugins/webapp", http.StatusOK, &active) != nil {
		return false
	}
	version := ""
	found := false
	for _, p := range active {
		if p.ID == pluginID {
			if found {
				return false
			}
			version, found = p.Version, true
		}
	}
	parts := stableV1.FindStringSubmatch(version)
	if parts == nil {
		return false
	}
	minor, errMinor := strconv.ParseUint(parts[1], 10, 64)
	patch, errPatch := strconv.ParseUint(parts[2], 10, 64)
	return errMinor == nil && errPatch == nil && (minor > 12 || minor == 12 && patch >= 9)
}

type admission struct {
	ice    []webrtc.ICEServer
	postID string
}

func (a admission) joinData(room string) map[string]string {
	data := map[string]string{"channelID": room}
	if a.postID != "" {
		data["expectedPostID"] = a.postID
	}
	return data
}

func (a admission) joined(ctx context.Context, client *http.Client, j joinRequest, connection string) bool {
	state, err := roster(ctx, client, j)
	if err != nil || (a.postID != "" && state.Call.PostID != a.postID) {
		return false
	}
	for _, member := range state.Call.Sessions {
		if member.Session == connection {
			return true
		}
	}
	return false
}

func preflight(ctx context.Context, client *http.Client, j joinRequest) (admission, error) {
	atomic := supportsAnswerOnly(ctx, client, j)
	// Older releases cannot atomically answer only. A non-admin in Test Mode
	// must be unable to create a call in this channel.
	if !atomic {
		if err := get(ctx, client, j, plugin+"/env", http.StatusForbidden, nil); err != nil {
			return admission{}, err
		}
	}
	var config callsConfig
	if err := get(ctx, client, j, plugin+"/config", http.StatusOK, &config); err != nil {
		return admission{}, err
	}
	if config.NeedsTURNCredentials == nil || (!atomic && (config.DefaultEnabled == nil || *config.DefaultEnabled)) {
		return admission{}, errors.New(denied)
	}
	if *config.NeedsTURNCredentials {
		var turn []iceServer
		if err := get(ctx, client, j, plugin+"/turn-credentials", http.StatusOK, &turn); err != nil {
			return admission{}, err
		}
		config.ICEServersConfigs = append(config.ICEServersConfigs, turn...)
	}
	if len(config.ICEServersConfigs) > 16 {
		return admission{}, errors.New(denied)
	}
	servers := make([]webrtc.ICEServer, 0, len(config.ICEServersConfigs))
	for _, s := range config.ICEServersConfigs {
		if len(s.URLs) == 0 || len(s.URLs) > 16 {
			return admission{}, errors.New(denied)
		}
		servers = append(servers, webrtc.ICEServer{URLs: s.URLs, Username: s.Username, Credential: s.Credential})
	}
	state, err := roster(ctx, client, j)
	if err != nil {
		return admission{}, err
	}
	a := admission{ice: servers}
	if atomic {
		if !identifier(state.Call.PostID) {
			return admission{}, errors.New(denied)
		}
		a.postID = state.Call.PostID
	} else if state.Enabled == nil || *state.Enabled {
		return admission{}, errors.New(denied)
	}
	for _, member := range state.Call.Sessions {
		if member.User == j.Requester && identifier(member.Session) {
			return a, nil
		}
	}
	return admission{}, errors.New(denied)
}
