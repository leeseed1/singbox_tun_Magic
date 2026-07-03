package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"math"
	"net"
	"net/http"
	"net/url"
	"os"
	"strconv"
	"strings"
	"time"
)

type speedtestResult struct {
	Tag          string         `json:"tag"`
	URL          string         `json:"url"`
	ResolvedTag  string         `json:"resolved_tag,omitempty"`
	Server       string         `json:"server,omitempty"`
	TCPing       *tcpingSummary `json:"tcping,omitempty"`
	TCPingError  string         `json:"tcping_error,omitempty"`
	DelayMS      *int           `json:"delay_ms,omitempty"`
	DelayError   string         `json:"delay_error,omitempty"`
	DelayAPIPath string         `json:"delay_api_path,omitempty"`
}

type tcpingSummary struct {
	Attempts int   `json:"attempts"`
	OK       int   `json:"ok"`
	ValuesMS []int `json:"values_ms"`
	MinMS    int   `json:"min_ms"`
	AvgMS    int   `json:"avg_ms"`
}

type clashProxyInfo struct {
	Now string `json:"now"`
}

type clashDelay struct {
	Delay int `json:"delay"`
}

func speedtestCmd(args []string) error {
	fs := flag.NewFlagSet("speedtest", flag.ContinueOnError)
	fs.SetOutput(os.Stderr)
	dataDir := fs.String("data-dir", defaultDataDir(), "module data directory")
	tag := fs.String("tag", "proxy", "outbound tag")
	testURL := fs.String("url", "https://www.gstatic.com/generate_204", "HTTP URL for real delay")
	timeoutMS := fs.Int("timeout-ms", 8000, "per-probe timeout in milliseconds")
	attempts := fs.Int("attempts", 3, "tcping attempts")
	if err := fs.Parse(args); err != nil {
		return err
	}
	if fs.NArg() > 0 {
		*tag = fs.Arg(0)
	}
	if fs.NArg() > 1 {
		*testURL = fs.Arg(1)
	}
	if fs.NArg() > 2 {
		value, err := strconv.Atoi(fs.Arg(2))
		if err != nil {
			return fmt.Errorf("invalid timeout-ms %q", fs.Arg(2))
		}
		*timeoutMS = value
	}
	if *tag == "" {
		return fmt.Errorf("tag is required")
	}
	if *timeoutMS < 500 || *timeoutMS > 30000 {
		return fmt.Errorf("timeout-ms must be between 500 and 30000")
	}
	if *attempts < 1 || *attempts > 10 {
		return fmt.Errorf("attempts must be between 1 and 10")
	}

	p := newPaths(*dataDir)
	outbounds, err := readJSONFile[[]any](p.outboundsFile)
	if err != nil {
		return fmt.Errorf("outbounds: %w", err)
	}
	normalizeOutbounds(outbounds)
	values := defaultSettings()
	_ = mergeEnvFile(values, p.settingsFile)
	_ = mergeEnvFile(values, p.apiEnvFile)

	result := speedtestResult{Tag: *tag, URL: *testURL}
	timeout := time.Duration(*timeoutMS) * time.Millisecond
	api := clashAPIClient{host: values["SBMAGIC_API_HOST"], port: values["SBMAGIC_API_PORT"], secret: values["SBMAGIC_API_SECRET"], timeout: timeout}
	if api.host == "" {
		api.host = "127.0.0.1"
	}

	resolvedTag, outbound := resolveOutboundForTCPing(outbounds, *tag, api, map[string]bool{})
	result.ResolvedTag = resolvedTag
	server, err := outboundTCPAddress(outbound, *testURL)
	if err != nil {
		result.TCPingError = err.Error()
	} else {
		result.Server = server
		tcping, err := tcping(server, *attempts, timeout)
		if err != nil {
			result.TCPingError = err.Error()
		} else {
			result.TCPing = tcping
		}
	}

	delay, apiPath, err := api.delay(*tag, *testURL, *timeoutMS)
	result.DelayAPIPath = apiPath
	if err != nil {
		result.DelayError = err.Error()
	} else {
		result.DelayMS = &delay
	}

	data, err := json.MarshalIndent(result, "", "  ")
	if err != nil {
		return err
	}
	fmt.Println(string(data))
	return nil
}

type clashAPIClient struct {
	host    string
	port    string
	secret  string
	timeout time.Duration
}

func (c clashAPIClient) get(path string, out any) error {
	if c.port == "" || c.port == "auto" {
		return fmt.Errorf("sing-box API is not running")
	}
	client := http.Client{Timeout: c.timeout}
	req, err := http.NewRequest(http.MethodGet, "http://"+net.JoinHostPort(c.host, c.port)+path, nil)
	if err != nil {
		return err
	}
	if c.secret != "" {
		req.Header.Set("Authorization", "Bearer "+c.secret)
	}
	resp, err := client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return fmt.Errorf("HTTP %d", resp.StatusCode)
	}
	return json.NewDecoder(resp.Body).Decode(out)
}

func (c clashAPIClient) proxyNow(tag string) string {
	var info clashProxyInfo
	if err := c.get("/proxies/"+url.PathEscape(tag), &info); err != nil {
		return ""
	}
	return info.Now
}

func (c clashAPIClient) delay(tag, testURL string, timeoutMS int) (int, string, error) {
	path := "/proxies/" + url.PathEscape(tag) + "/delay?timeout=" + strconv.Itoa(timeoutMS) + "&url=" + url.QueryEscape(testURL)
	var out clashDelay
	err := c.get(path, &out)
	return out.Delay, path, err
}

func resolveOutboundForTCPing(outbounds []any, tag string, api clashAPIClient, visiting map[string]bool) (string, map[string]any) {
	if visiting[tag] {
		return tag, nil
	}
	visiting[tag] = true
	outbound := findOutboundByTag(outbounds, tag)
	if outbound == nil {
		return tag, nil
	}
	switch stringValue(outbound["type"]) {
	case "selector", "urltest", "fallback", "loadbalance":
		next := api.proxyNow(tag)
		if next == "" {
			next = stringValueExact(outbound["default"])
		}
		if next == "" {
			for _, candidate := range anyStringSlice(outbound["outbounds"]) {
				if candidate != "" {
					next = candidate
					break
				}
			}
		}
		if next != "" && next != tag {
			return resolveOutboundForTCPing(outbounds, next, api, visiting)
		}
	}
	return tag, outbound
}

func anyStringSlice(value any) []string {
	raw, ok := value.([]any)
	if !ok {
		return nil
	}
	out := make([]string, 0, len(raw))
	for _, item := range raw {
		if s, ok := item.(string); ok && s != "" {
			out = append(out, s)
		}
	}
	return out
}

func outboundTCPAddress(outbound map[string]any, testURL string) (string, error) {
	if outbound == nil {
		return "", fmt.Errorf("outbound not found")
	}
	if stringValue(outbound["type"]) == "direct" {
		return urlTCPAddress(testURL)
	}
	server := stringValueExact(outbound["server"])
	if server == "" {
		server = stringValueExact(outbound["address"])
	}
	if server == "" {
		return "", fmt.Errorf("outbound has no server")
	}
	port := intValue(outbound["server_port"])
	if port == 0 {
		port = intValue(outbound["port"])
	}
	if port == 0 {
		port = 443
	}
	return net.JoinHostPort(server, strconv.Itoa(port)), nil
}

func urlTCPAddress(rawURL string) (string, error) {
	parsed, err := url.Parse(rawURL)
	if err != nil {
		return "", err
	}
	host := parsed.Hostname()
	if host == "" {
		return "", fmt.Errorf("url has no host")
	}
	port := parsed.Port()
	if port == "" {
		switch parsed.Scheme {
		case "http":
			port = "80"
		default:
			port = "443"
		}
	}
	return net.JoinHostPort(host, port), nil
}

func intValue(value any) int {
	switch v := value.(type) {
	case float64:
		return int(v)
	case int:
		return v
	case string:
		i, _ := strconv.Atoi(strings.TrimSpace(v))
		return i
	default:
		return 0
	}
}

func tcping(address string, attempts int, timeout time.Duration) (*tcpingSummary, error) {
	values := []int{}
	var lastErr error
	dialer := tcpingDialer(timeout)
	for i := 0; i < attempts; i++ {
		ctx, cancel := context.WithTimeout(context.Background(), timeout)
		start := time.Now()
		conn, err := dialer.DialContext(ctx, "tcp", address)
		elapsed := int(math.Round(float64(time.Since(start).Microseconds()) / 1000))
		cancel()
		if err != nil {
			lastErr = err
			continue
		}
		_ = conn.Close()
		if elapsed < 1 {
			elapsed = 1
		}
		values = append(values, elapsed)
	}
	if len(values) == 0 {
		return nil, lastErr
	}
	min := values[0]
	sum := 0
	for _, value := range values {
		if value < min {
			min = value
		}
		sum += value
	}
	return &tcpingSummary{
		Attempts: attempts,
		OK:       len(values),
		ValuesMS: values,
		MinMS:    min,
		AvgMS:    int(math.Round(float64(sum) / float64(len(values)))),
	}, nil
}
