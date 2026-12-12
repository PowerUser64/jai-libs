# Runs examples/clone_https with three local HTTPS servers, for CI, in place of public test sites:
#   python serve.py <program> [arguments...]
# With the argument `local`, the example talks to these servers only.
# The servers listen on 127.0.0.1, each with a certificate from this folder: self-signed.pem (signed by itself),
# expired.pem (signed by ca.pem, valid only in 2000) and good.pem (signed by ca.pem, valid until 2126). All three use
# server.key. These are test certificates and a test key, for 127.0.0.1 only: never use them for anything else.
# The program gets four more arguments: the self-signed URL, the expired URL, ca.pem and the good URL. Exits with its code.
# Remade with OpenSSL 3.4 or later (-not_before and -not_after): see the commands in README.md, "HTTPS".
import os, socket, ssl, subprocess, sys, threading

HERE = os.path.dirname(os.path.abspath(__file__))

def serve(listener, context):
    while True:
        try:
            connection, _ = listener.accept()
        except OSError:
            return
        threading.Thread(target=answer, args=(connection, context), daemon=True).start()

def answer(connection, context):
    try:
        with context.wrap_socket(connection, server_side=True) as tls:
            tls.settimeout(30)
            request = b""
            while b"\r\n\r\n" not in request:
                chunk = tls.recv(4096)
                if not chunk:
                    return
                request += chunk
            # Not a Git server: a client that trusts the certificate gets this far and is told so.
            tls.sendall(b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
    except (OSError, ssl.SSLError):
        pass  # A client refusing the certificate ends the handshake: that's the point.
    finally:
        connection.close()

def start(certificate):
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(os.path.join(HERE, certificate), os.path.join(HERE, "server.key"))
    listener = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    listener.bind(("127.0.0.1", 0))
    listener.listen(16)
    threading.Thread(target=serve, args=(listener, context), daemon=True).start()
    return "https://127.0.0.1:%d/x.git" % listener.getsockname()[1]

def main():
    if len(sys.argv) < 2:
        sys.exit("usage: python serve.py <program> [arguments...]")
    urls = [start(name) for name in ("self-signed.pem", "expired.pem", "good.pem")]
    command = sys.argv[1:] + [urls[0], urls[1], os.path.join(HERE, "ca.pem"), urls[2]]
    print("serving:", " ".join(urls), flush=True)
    sys.exit(subprocess.call(command))

main()
