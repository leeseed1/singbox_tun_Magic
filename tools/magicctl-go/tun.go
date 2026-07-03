package main

const whitelistSentinelUID = 4294967294

func renderTunInbound(s settings, includePkgs, excludePkgs []string, includeUids, excludeUids []uint64) map[string]any {
	addresses := []string{"172.19.0.1/30"}
	if s.IPv6Mode != "off" {
		addresses = append(addresses, "fdfe:dcba:9876::1/126")
	}
	tun := map[string]any{
		"type":           "tun",
		"tag":            "tun-in",
		"interface_name": s.Interface,
		"address":        addresses,
		"mtu":            s.MTU,
		"auto_route":     s.AutoRoute,
		"auto_redirect":  s.AutoRedirect,
		"strict_route":   s.StrictRoute,
		"udp_timeout":    s.UDPTimeout,
		"stack":          s.Stack,
	}
	if s.Stack == "gvisor" && s.EndpointIndependentNAT {
		tun["endpoint_independent_nat"] = true
	}
	if s.PackageMode == "white" {
		uids := []uint64{whitelistSentinelUID}
		uids = append(uids, includeUids...)
		tun["include_uid"] = uids
		if len(includePkgs) > 0 {
			tun["include_package"] = includePkgs
		}
	} else {
		if len(excludePkgs) > 0 {
			tun["exclude_package"] = excludePkgs
		}
		if len(excludeUids) > 0 {
			tun["exclude_uid"] = excludeUids
		}
	}
	return tun
}
