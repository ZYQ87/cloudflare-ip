// Package bridge 把开源 frp 客户端（Apache-2.0，锁定 v0.65.0，与大阪现有
// frps 同版本）封装成 gomobile 可绑定的极简接口，供 iOS 壳 App 调用。
//
// 安全模型：手机只做 frpc，把电视 ADB 端口转发到跳板机 frps 的
// remotePort；跳板机 frps 配置 proxyBindAddr = "127.0.0.1"，转发端口
// 只绑跳板机本机回环，公网扫不到 ADB。助手 SSH 进跳板机后连
// 127.0.0.1:remotePort 操作电视。
package bridge

import (
	"context"
	"errors"
	"fmt"
	"net"
	"sync"
	"time"

	"github.com/fatedier/frp/client"
	v1 "github.com/fatedier/frp/pkg/config/v1"
	"github.com/fatedier/frp/pkg/util/log"
)

// Version 返回桥接层版本，供界面日志确认包没拿错。
func Version() string { return "laojia-bridge 1.0.0 (frp v0.65.0)" }

var (
	mu        sync.Mutex
	svc       *client.Service
	cancel    context.CancelFunc
	running   bool
	lastError string
)

// Start 启动 frpc：连 serverAddr:serverPort（大阪跳板或 NAS 直连，由
// 界面切换决定），把 tvIP:tvPort 转发到跳板机 remotePort。
// logPath 为 App 沙盒内日志文件路径，frp 日志写到这里，界面轮询展示。
// 本函数立即返回，连接在后台重试（LoginFailExit=false），断线自动重连。
func Start(serverAddr string, serverPort int64, token string, tvIP string, tvPort int64, remotePort int64, logPath string) error {
	mu.Lock()
	defer mu.Unlock()
	if running {
		return errors.New("已经在运行，先点停止")
	}
	if serverAddr == "" || token == "" {
		return errors.New("服务器配置未注入（地址或密钥为空）")
	}
	if net.ParseIP(tvIP) == nil {
		return fmt.Errorf("电视 IP 不合法：%s", tvIP)
	}
	if serverPort < 1 || serverPort > 65535 || tvPort < 1 || tvPort > 65535 || remotePort < 1 || remotePort > 65535 {
		return errors.New("端口不合法")
	}

	if logPath != "" {
		log.InitLogger(logPath, "info", 3, true)
	}

	loginFailExit := false
	common := &v1.ClientCommonConfig{
		ServerAddr:    serverAddr,
		ServerPort:    int(serverPort),
		LoginFailExit: &loginFailExit, // 断线/连不上自动重试，界面切线路时手动停再启
	}
	common.Auth.Token = token
	common.Log.To = logPath
	common.Log.Level = "info"
	common.Transport.DialServerTimeout = 10
	// 心跳保活：老家网络抖动时尽快发现断线并重连
	common.Transport.HeartbeatInterval = 20
	common.Transport.HeartbeatTimeout = 60

	proxyCfg := &v1.TCPProxyConfig{
		ProxyBaseConfig: v1.ProxyBaseConfig{
			Name: "laojia-tv-adb",
			Type: "tcp",
			ProxyBackend: v1.ProxyBackend{
				LocalIP:   tvIP,
				LocalPort: int(tvPort),
			},
		},
		RemotePort: int(remotePort),
	}
	// 传输加密：即使走公网中转，ADB 流量也不裸奔
	proxyCfg.Transport.UseEncryption = true
	proxyCfg.Complete("")

	s, err := client.NewService(client.ServiceOptions{
		Common:    common,
		ProxyCfgs: []v1.ProxyConfigurer{proxyCfg},
	})
	if err != nil {
		lastError = err.Error()
		return err
	}

	ctx, cancelFn := context.WithCancel(context.Background())
	svc = s
	cancel = cancelFn
	running = true
	lastError = ""

	go func() {
		err := s.Run(ctx)
		mu.Lock()
		defer mu.Unlock()
		// 只有还是当前这一代服务时才更新状态，避免停止后旧 goroutine 覆盖新状态
		if svc == s {
			running = false
			svc = nil
			cancel = nil
			if err != nil && !errors.Is(err, context.Canceled) {
				lastError = err.Error()
			}
		}
	}()
	return nil
}

// Stop 停止 frpc 并断开与跳板机的连接。
func Stop() {
	mu.Lock()
	s := svc
	c := cancel
	svc = nil
	cancel = nil
	running = false
	mu.Unlock()
	if c != nil {
		c()
	}
	if s != nil {
		s.Close()
	}
	// 给后台 goroutine 一点时间收尾，避免紧接着 Start 时端口/状态打架
	time.Sleep(300 * time.Millisecond)
}

// IsRunning 返回 frpc 是否在运行（不代表已连上跳板机，看日志确认注册成功）。
func IsRunning() bool {
	mu.Lock()
	defer mu.Unlock()
	return running
}

// LastError 返回最近一次致命错误，没有则为空字符串。
func LastError() string {
	mu.Lock()
	defer mu.Unlock()
	return lastError
}
