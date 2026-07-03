//go:build !android

package main

import (
	"net"
	"time"
)

func dnsDialer() *net.Dialer {
	return &net.Dialer{Timeout: 10 * time.Second}
}
