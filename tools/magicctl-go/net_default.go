//go:build !android

package main

import (
	"net"
	"time"
)

func tcpingDialer(timeout time.Duration) *net.Dialer {
	return &net.Dialer{Timeout: timeout}
}
