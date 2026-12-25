package main

import (
	"bytes"
	"io"
	"net"
	"net/http"
	"testing"
	"time"

	"github.com/abenz1267/elephant/v2/pkg/pb/pb"
)

type iconSite chan struct{}

func (s iconSite) RoundTrip(*http.Request) (*http.Response, error) {
	<-s
	return &http.Response{StatusCode: http.StatusOK, Body: io.NopCloser(bytes.NewReader(pngMagic))}, nil
}

// An icon that lands after the next key must not put the old row back.
func TestLateIconKeepsTheNewRow(t *testing.T) {
	for _, c := range []struct {
		name, now string
		updates   bool
	}{
		{"same text", "zeb", true},
		{"typed on", "zebra", false},
	} {
		t.Run(c.name, func(t *testing.T) {
			t.Setenv("XDG_CACHE_HOME", t.TempDir())
			site := make(iconSite)
			old := httpClient.Transport
			httpClient.Transport = site
			defer func() { httpClient.Transport = old }()

			f := &faviconCache{inflight: map[string]bool{}, missing: map[string]bool{}}
			client, server := net.Pipe()
			defer client.Close()

			f.asked("zeb")
			f.want(server, 1, "zeb", &pb.QueryResponse_Item{Text: "Search for zeb", Subtext: "example.org"})
			f.asked(c.now)
			close(site)

			client.SetReadDeadline(time.Now().Add(time.Second))
			_, err := io.ReadFull(client, make([]byte, 5))
			if got := err == nil; got != c.updates {
				t.Errorf("row updated: %v, want %v", got, c.updates)
			}
		})
	}
}
