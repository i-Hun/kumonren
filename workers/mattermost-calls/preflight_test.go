package main

import (
	"context"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestJoinRequiresSameLiveCallAndCannotCreateOne(t *testing.T) {
	for _, scenario := range []struct {
		name                              string
		defaults, enabled, admin, present bool
		call, version, post               string
		accept                            bool
	}{
		{name: "join", present: true, call: aliceSession, accept: true},
		{name: "no live caller", call: aliceSession},
		{name: "replacement call", present: true, call: bobSession},
		{name: "default can create", defaults: true, present: true, call: aliceSession},
		{name: "channel can create", enabled: true, present: true, call: aliceSession},
		{name: "admin can create", admin: true, present: true, call: aliceSession},
		{name: "atomic enabled channel", defaults: true, enabled: true, present: true, call: aliceSession, version: "1.12.9", post: bobSession, accept: true},
		{name: "atomic later patch", enabled: true, present: true, call: aliceSession, version: "1.12.10", post: bobSession, accept: true},
		{name: "atomic later minor", enabled: true, present: true, call: aliceSession, version: "1.13.0", post: bobSession, accept: true},
		{name: "atomic needs post", enabled: true, present: true, call: aliceSession, version: "1.12.9"},
		{name: "atomic rejects malformed post", present: true, call: aliceSession, version: "1.12.9", post: "invalid"},
		{name: "atomic still needs caller", enabled: true, call: aliceSession, version: "1.12.9", post: bobSession},
		{name: "atomic still needs same call", enabled: true, present: true, call: bobSession, version: "1.12.9", post: bobSession},
		{name: "old enabled forbidden", enabled: true, present: true, call: aliceSession, version: "1.11.7", post: bobSession},
		{name: "below floor", enabled: true, present: true, call: aliceSession, version: "1.12.8", post: bobSession},
		{name: "prerelease", enabled: true, present: true, call: aliceSession, version: "1.13.0-rc.1", post: bobSession},
		{name: "build metadata", enabled: true, present: true, call: aliceSession, version: "1.12.9+local", post: bobSession},
		{name: "noncanonical", enabled: true, present: true, call: aliceSession, version: "1.012.9", post: bobSession},
		{name: "different major", enabled: true, present: true, call: aliceSession, version: "2.0.0", post: bobSession},
	} {
		t.Run(scenario.name, func(t *testing.T) {
			fake := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				if r.Header.Get("Authorization") != "Bearer fixture-token" {
					w.WriteHeader(401)
					return
				}
				switch r.URL.Path {
				case "/api/v4/plugins/webapp":
					if scenario.version == "" {
						w.WriteHeader(404)
						return
					}
					fmt.Fprintf(w, `[{"id":"com.mattermost.calls","version":%q}]`, scenario.version)
				case plugin + "/env":
					if !scenario.admin {
						w.WriteHeader(403)
					}
				case plugin + "/config":
					fmt.Fprintf(w, `{"DefaultEnabled":%t,"NeedsTURNCredentials":false}`, scenario.defaults)
				case plugin + "/" + aliceSession:
					members := "[]"
					if scenario.present {
						members = fmt.Sprintf(`[{"user_id":%q,"session_id":%q}]`, bobSession, aliceSession)
					}
					fmt.Fprintf(w, `{"channel_id":%q,"enabled":%t,"call":{"id":%q,"post_id":%q,"sessions":%s}}`, aliceSession, scenario.enabled, scenario.call, scenario.post, members)
				default:
					w.WriteHeader(404)
				}
			}))
			defer fake.Close()
			req := joinRequest{URL: fake.URL, Token: "fixture-token", Room: aliceSession, Call: aliceSession, Requester: bobSession}
			ctx := context.Background()
			a, err := preflight(ctx, fake.Client(), req)
			if (err == nil) != scenario.accept {
				t.Fatalf("accept=%t, got %v", scenario.accept, err)
			}
			if err == nil {
				data := a.joinData(req.Room)
				if data["channelID"] != req.Room || data["expectedPostID"] != scenario.post {
					t.Fatalf("wrong join payload: %v", data)
				}
				if !a.joined(ctx, fake.Client(), req, aliceSession) || a.joined(ctx, fake.Client(), req, bobSession) {
					t.Fatal("post-join check did not require the actual joined session")
				}
				other := req
				other.Call = bobSession
				if a.joined(ctx, fake.Client(), other, aliceSession) {
					t.Fatal("post-join check accepted a different call")
				}
			}
		})
	}
}
