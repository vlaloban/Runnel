import http.server, threading, time, subprocess
class Stream(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path=='/failure':
            self.send_error(503)
            return
        self.send_response(200)
        if self.path=='/known':
            self.send_header('Content-Length','1048576')
        self.end_headers()
        for i in range(16):
            try:
                self.wfile.write(bytes(65536))
                time.sleep(0.04)
            except OSError:
                break

with http.server.ThreadingHTTPServer(('127.0.0.1',0),Stream) as server:
    threading.Thread(target=server.serve_forever,daemon=True).start()
    subprocess.run(['build/transfer-checks','http://127.0.0.1:'+str(server.server_port)],check=True,timeout=20)
    server.shutdown()
