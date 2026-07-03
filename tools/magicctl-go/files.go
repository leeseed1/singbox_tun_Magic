package main

import (
	"encoding/json"
	"fmt"
	"os"
	"strconv"
	"strings"
)

const maxUserConfiguredUID = whitelistSentinelUID - 1

func readJSONFile[T any](path string) (T, error) {
	var out T
	data, err := os.ReadFile(path)
	if err != nil {
		return out, err
	}
	if err := json.Unmarshal(data, &out); err != nil {
		return out, err
	}
	return out, nil
}

func readListFile(path string) ([]string, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	items := []string{}
	for _, raw := range strings.Split(string(data), "\n") {
		line := strings.TrimSpace(strings.TrimSuffix(raw, "\r"))
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		items = append(items, line)
	}
	return items, nil
}

func readUIDListFile(path string) ([]uint64, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	uids := []uint64{}
	seen := map[uint64]bool{}
	for _, raw := range strings.Split(string(data), "\n") {
		line := strings.TrimSpace(strings.TrimSuffix(raw, "\r"))
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		uid, err := strconv.ParseUint(line, 10, 64)
		if err != nil {
			return nil, err
		}
		if uid > maxUserConfiguredUID {
			return nil, fmt.Errorf("uid %d is out of supported range 0-%d", uid, maxUserConfiguredUID)
		}
		if seen[uid] {
			continue
		}
		seen[uid] = true
		uids = append(uids, uid)
	}
	return uids, nil
}

func fileHasContent(path string) bool {
	stat, err := os.Stat(path)
	return err == nil && stat.Size() > 0
}
