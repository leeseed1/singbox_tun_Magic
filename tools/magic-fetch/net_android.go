//go:build android

package main

import (
	"context"
	"net"
	"os"
	"strings"
	"sync/atomic"
	"time"
)

// dnsServers returns the resolver targets for the fetch helper. The module's
// configured local (direct) DNS server is preferred so the helper follows the
// same direct resolver the core uses for bootstrap/CN domains; magicctl passes
// it in via SBMAGIC_DNS_LOCAL_SERVER. Public servers stay as fallbacks so a
// missing/unreachable configured server never leaves the helper resolving via
// Android's absent /etc/resolv.conf (which degrades to [::1]:53).
func dnsServers() []string {
	servers := []string{}
	if configured := strings.TrimSpace(os.Getenv("SBMAGIC_DNS_LOCAL_SERVER")); configured != "" {
		servers = append(servers, ensureDNSPort(configured))
	}
	for _, fallback := range []string{"223.5.5.5:53", "1.1.1.1:53"} {
		if !containsString(servers, fallback) {
			servers = append(servers, fallback)
		}
	}
	return servers
}

func ensureDNSPort(server string) string {
	if _, _, err := net.SplitHostPort(server); err == nil {
		return server
	}
	return net.JoinHostPort(server, "53")
}

func containsString(list []string, value string) bool {
	for _, item := range list {
		if item == value {
			return true
		}
	}
	return false
}

func dnsDialer() *net.Dialer {
	var next uint32
	servers := dnsServers()
	resolver := &net.Resolver{
		PreferGo: true,
		Dial: func(ctx context.Context, _, _ string) (net.Conn, error) {
			d := net.Dialer{Timeout: 5 * time.Second}
			idx := atomic.AddUint32(&next, 1)
			return d.DialContext(ctx, "udp", servers[int(idx)%len(servers)])
		},
	}
	return &net.Dialer{
		Timeout:  10 * time.Second,
		Resolver: resolver,
	}
}
