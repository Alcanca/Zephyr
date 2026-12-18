import os
from pathlib import Path
import signal
import socket
import subprocess
import sys
import time

binary, directory = sys.argv[1:]
path = str(Path(directory) / 'helper.sock')
process = subprocess.Popen([binary, '--server', path], restore_signals=True)

def connect():
    client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    client.settimeout(2)
    client.connect(path)
    return client

def ping():
    with connect() as client:
        client.sendall(b'PING\n')
        assert client.recv(128) == b'PONG 6\n'

try:
    for _ in range(100):
        if Path(path).exists():
            break
        assert process.poll() is None
        time.sleep(.02)
    with connect() as stalled:
        stalled.sendall(b'SET 0.')
        started = time.monotonic()
        ping()
        assert time.monotonic() - started < .4, 'Incomplete request blocked PING'
        time.sleep(1.15)
        assert stalled.recv(128) == b'', 'Incomplete request did not expire'
    print('PASS: incomplete command does not block health checks and expires')
    for _ in range(20):
        client = connect()
        client.sendall(b'PING\n')
        client.close()
        time.sleep(.01)
    ping()
    assert process.poll() is None, 'Closed peer killed helper (SIGPIPE)'
    print('PASS: abandoned responses cannot terminate helper')
    with connect() as unauthorized:
        unauthorized.sendall(b'SET 0.5\n')
        assert unauthorized.recv(256).startswith(b'ERR Client authentication failed.')
    with connect() as recovery:
        recovery.sendall(b'AUTO\n')
        assert recovery.recv(128) == b'OK\n'
    print('PASS: unsigned manual IPC rejected; Automatic remains available')
    with connect() as malformed:
        malformed.sendall(b'SET ' + b'1' * 129 + b'\n')
        try:
            assert malformed.recv(128) == b''
        except ConnectionResetError:
            pass
    ping()
    print('PASS: overlong command rejected without killing helper')
    # Trickle input must not reset the absolute command deadline.
    with connect() as slow:
        start = time.monotonic()
        for byte in b'PING':
            try:
                slow.sendall(bytes([byte]))
            except BrokenPipeError:
                break
            time.sleep(.36)
        assert slow.recv(128) == b''
        assert time.monotonic() - start < 2
    ping()
    print('PASS: slow trickle cannot extend the request deadline')
finally:
    if process.poll() is None:
        process.terminate()
    process.wait(timeout=3)
