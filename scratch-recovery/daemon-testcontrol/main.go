package main
import (
 "fmt"
 "net/http/httptest"
 "os"
 "tailscale.com/tailcfg"
 "tailscale.com/tstest/integration/testcontrol"
)
func main() {
 s := &testcontrol.Server{HoldMapRequest: func(*tailcfg.MapRequest) func() { os.WriteFile(os.Args[1], []byte("map"), 0600); select {} }}
 s.HTTPTestServer = httptest.NewUnstartedServer(s)
 s.HTTPTestServer.Start()
 fmt.Println(s.HTTPTestServer.URL)
 select {}
}
