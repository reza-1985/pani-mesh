package xray

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/common/session"
	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/infra/conf/serial"
)

type sniProbeRequest struct {
	Outbounds []json.RawMessage `json:"outbounds"`
	SNIs      []string          `json:"snis"`
	ProbeURL  string            `json:"probeUrl"`
	TimeoutMs int               `json:"timeoutMs"`
}

type sniProbeResponse struct {
	OK            bool   `json:"ok"`
	SNI           string `json:"sni,omitempty"`
	OutboundIndex int    `json:"outboundIndex,omitempty"`
	LatencyMs     int64  `json:"latencyMs,omitempty"`
	Cancelled     bool   `json:"cancelled,omitempty"`
	Error         string `json:"error,omitempty"`
}

var sniProbeControl struct {
	mu     sync.Mutex
	id     uint64
	cancel func()
}

// CancelSNIProbe cancels any in-flight ProbeMasqueSNIJSON call.
func CancelSNIProbe() {
	sniProbeControl.mu.Lock()
	cancel := sniProbeControl.cancel
	sniProbeControl.mu.Unlock()
	if cancel != nil {
		cancel()
	}
}

func encodeSNIProbeResponse(resp sniProbeResponse) string {
	raw, err := json.Marshal(resp)
	if err != nil {
		return `{"ok":false,"error":"encode response failed"}`
	}
	return string(raw)
}

func buildSNIOutbound(template json.RawMessage, tag, sni string) (map[string]any, error) {
	var outbound map[string]any
	if err := json.Unmarshal(template, &outbound); err != nil {
		return nil, err
	}
	if outbound == nil {
		return nil, errors.New("outbound template must be an object")
	}
	outbound["tag"] = tag
	stream, ok := outbound["streamSettings"].(map[string]any)
	if !ok || stream == nil {
		return nil, errors.New("outbound missing streamSettings")
	}
	tlsSettings, ok := stream["tlsSettings"].(map[string]any)
	if !ok || tlsSettings == nil {
		return nil, errors.New("outbound missing tlsSettings")
	}
	tlsSettings["serverName"] = sni
	return outbound, nil
}

// ProbeMasqueSNIJSON tests a batch of candidate MASQUE SNIs in parallel using a temporary
// headless Xray instance (no TUN device). Returns JSON with the first SNI that successfully
// completes an HTTP GET to probeUrl.
func ProbeMasqueSNIJSON(reqJSON string) string {
	var req sniProbeRequest
	if err := json.Unmarshal([]byte(reqJSON), &req); err != nil {
		return encodeSNIProbeResponse(sniProbeResponse{Error: fmt.Sprintf("invalid request: %v", err)})
	}
	if len(req.Outbounds) == 0 || len(req.SNIs) == 0 || req.ProbeURL == "" {
		return encodeSNIProbeResponse(sniProbeResponse{Error: "outbounds, snis, and probeUrl are required"})
	}
	timeoutMs := req.TimeoutMs
	if timeoutMs < 1500 {
		timeoutMs = 1500
	}
	if timeoutMs > 20000 {
		timeoutMs = 20000
	}
	timeout := time.Duration(timeoutMs) * time.Millisecond

	if err := reserveCore("sni-probe"); err != nil {
		return encodeSNIProbeResponse(sniProbeResponse{Error: err.Error()})
	}
	defer releaseCore()

	type probeTarget struct {
		tag           string
		sni           string
		outboundIndex int
	}
	outbounds := make([]map[string]any, 0, len(req.SNIs)*len(req.Outbounds))
	targets := make([]probeTarget, 0, len(req.SNIs)*len(req.Outbounds))
	for i, rawSNI := range req.SNIs {
		sni := strings.TrimSpace(rawSNI)
		if sni == "" {
			continue
		}
		for j, tmpl := range req.Outbounds {
			tag := fmt.Sprintf("sni-%d-%d", i, j)
			ob, err := buildSNIOutbound(tmpl, tag, sni)
			if err != nil {
				return encodeSNIProbeResponse(sniProbeResponse{Error: fmt.Sprintf("build outbound: %v", err)})
			}
			outbounds = append(outbounds, ob)
			targets = append(targets, probeTarget{tag: tag, sni: sni, outboundIndex: j})
		}
	}
	if len(targets) == 0 {
		return encodeSNIProbeResponse(sniProbeResponse{Error: "no valid SNIs to probe"})
	}

	rawConfig, err := json.Marshal(map[string]any{
		"log":       map[string]any{"loglevel": "warning"},
		"inbounds":  []any{},
		"outbounds": outbounds,
	})
	if err != nil {
		return encodeSNIProbeResponse(sniProbeResponse{Error: fmt.Sprintf("encode config: %v", err)})
	}
	parsed, err := serial.LoadJSONConfig(strings.NewReader(string(rawConfig)))
	if err != nil {
		return encodeSNIProbeResponse(sniProbeResponse{Error: fmt.Sprintf("parse config: %v", err)})
	}
	instance, err := core.New(parsed)
	if err != nil {
		return encodeSNIProbeResponse(sniProbeResponse{Error: fmt.Sprintf("create instance: %v", err)})
	}
	if err := instance.Start(); err != nil {
		_ = instance.Close()
		return encodeSNIProbeResponse(sniProbeResponse{Error: fmt.Sprintf("start instance: %v", err)})
	}

	var closeOnce sync.Once
	closeInstance := func() {
		closeOnce.Do(func() {
			_ = instance.Close()
		})
	}
	defer closeInstance()

	var cancelled atomic.Bool
	parentCtx, parentCancel := context.WithCancel(context.Background())
	defer parentCancel()

	stopProbe := func() {
		cancelled.Store(true)
		parentCancel()
	}

	sniProbeControl.mu.Lock()
	if prev := sniProbeControl.cancel; prev != nil {
		prev()
	}
	sniProbeControl.id++
	myID := sniProbeControl.id
	sniProbeControl.cancel = stopProbe
	sniProbeControl.mu.Unlock()

	defer func() {
		sniProbeControl.mu.Lock()
		if sniProbeControl.id == myID {
			sniProbeControl.cancel = nil
		}
		sniProbeControl.mu.Unlock()
	}()

	batchCtx, batchCancel := context.WithTimeout(parentCtx, timeout)
	defer batchCancel()

	type probeWin struct {
		sni           string
		outboundIndex int
		latencyMs     int64
	}
	winCh := make(chan probeWin, 1)

	var errMu sync.Mutex
	var lastErr error
	setLastErr := func(e error) {
		if e == nil {
			return
		}
		errMu.Lock()
		lastErr = e
		errMu.Unlock()
	}

	var wg sync.WaitGroup
	for _, target := range targets {
		wg.Add(1)
		go func(t probeTarget) {
			defer wg.Done()
			transport := &http.Transport{
				TLSHandshakeTimeout: timeout,
				DisableKeepAlives:   true,
				DialContext: func(ctx context.Context, network, addr string) (net.Conn, error) {
					dest, err := xnet.ParseDestination(network + ":" + addr)
					if err != nil {
						return nil, err
					}
					ctx = session.ContextWithContent(ctx, &session.Content{})
					ctx = session.SetForcedOutboundTagToContext(ctx, t.tag)
					return core.Dial(ctx, instance, dest)
				},
			}
			defer transport.CloseIdleConnections()
			client := &http.Client{Transport: transport}

			httpReq, err := http.NewRequestWithContext(batchCtx, http.MethodGet, req.ProbeURL, nil)
			if err != nil {
				setLastErr(err)
				return
			}
			start := time.Now()
			resp, err := client.Do(httpReq)
			if err != nil {
				setLastErr(err)
				return
			}
			_, copyErr := io.Copy(io.Discard, resp.Body)
			_ = resp.Body.Close()
			if copyErr != nil {
				setLastErr(copyErr)
				return
			}
			if resp.StatusCode != http.StatusOK && resp.StatusCode != http.StatusNoContent {
				setLastErr(fmt.Errorf("HTTP %s", resp.Status))
				return
			}
			select {
			case winCh <- probeWin{sni: t.sni, outboundIndex: t.outboundIndex, latencyMs: time.Since(start).Milliseconds()}:
				batchCancel()
			default:
			}
		}(target)
	}

	allDone := make(chan struct{})
	go func() {
		wg.Wait()
		close(allDone)
	}()

	var winner *probeWin
	select {
	case w := <-winCh:
		winner = &w
	case <-allDone:
		select {
		case w := <-winCh:
			winner = &w
		default:
		}
	case <-batchCtx.Done():
		select {
		case w := <-winCh:
			winner = &w
		default:
		}
	}

	batchCancel()
	closeInstance()

	select {
	case <-allDone:
	case <-time.After(2 * time.Second):
	}

	if winner != nil {
		return encodeSNIProbeResponse(sniProbeResponse{
			OK:            true,
			SNI:           winner.sni,
			OutboundIndex: winner.outboundIndex,
			LatencyMs:     winner.latencyMs,
		})
	}
	if cancelled.Load() {
		return encodeSNIProbeResponse(sniProbeResponse{Cancelled: true})
	}
	errMu.Lock()
	errMsg := "no SNI responded in time"
	if lastErr != nil {
		errMsg = lastErr.Error()
	}
	errMu.Unlock()
	return encodeSNIProbeResponse(sniProbeResponse{Error: errMsg})
}
