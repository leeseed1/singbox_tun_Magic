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

func tcpingDialer(timeout time.Duration) *net.Dialer {
	return &net.Dialer{
		Timeout:  timeout,
		Resolver: literalDNSResolver(),
	}
}

// literalDNSResolver resolves via the module's configured local (direct) DNS
// server when magicctl passes it in through SBMAGIC_DNS_LOCAL_SERVER, falling
// back to public servers. Without this, Go's pure resolver on Android has no
// /etc/resolv.conf and degrades to [::1]:53, hanging the helper's own lookups.
func literalDNSResolver() *net.Resolver {
	var next uint32
	servers := dnsServers()
	return &net.Resolver{
		PreferGo: true,
		Dial: func(ctx context.Context, _, _ string) (net.Conn, error) {
			d := net.Dialer{Timeout: 5 * time.Second}
			idx := atomic.AddUint32(&next, 1)
			return d.DialContext(ctx, "udp", servers[int(idx)%len(servers)])
		},
	}
}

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
