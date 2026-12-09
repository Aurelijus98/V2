"""HTTPS static server for out/www on :443 as www.googleapis.com (LOCAL tests only)."""
import functools, http.server, ssl

handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory="/mock/www")
httpd = http.server.ThreadingHTTPServer(("0.0.0.0", 443), handler)
ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
ctx.load_cert_chain("/mock/tls.crt", "/mock/tls.key")
httpd.socket = ctx.wrap_socket(httpd.socket, server_side=True)
httpd.serve_forever()
