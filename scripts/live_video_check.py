#!/usr/bin/env python3
"""Run the app's live session in real WebKit on the build Mac, against a stand-in duck.

Ships the working tree, copies DuckStudio/Sources/LiveVideoHost.swift and duck-live.html into
tools/live-video-harness, builds it there and runs it. The harness prints PASS/FAIL lines and this
exits with its status. Connection details and the password come from mac_compile_check.py.
It works in its own directory on the Mac (~/live-video-check) and leaves it for the next build.
"""
import sys

import paramiko

import mac_compile_check as mac

DIR = f"{mac.REMOTE_HOME}/live-video-check"
RUN = f"""export HOME={mac.Q_HOME} CFFIXED_USER_HOME={mac.Q_HOME}
mkdir -p {DIR} && cd {DIR} && tar xzf ../live-video-src.tgz && rm -f ../live-video-src.tgz
cd tools/live-video-harness
cp ../../DuckStudio/Sources/LiveVideoHost.swift Sources/LiveVideoHarness/
swift build > build.txt 2>&1 || {{ grep -E 'error' build.txt | head -40; exit 1; }}
bin=$(swift build --show-bin-path)
cp ../../DuckStudio/Resources/duck-live.html "$bin/"
"$bin/LiveVideoHarness" 2>/dev/null
"""


def main() -> int:
    client = paramiko.SSHClient()
    client.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    client.connect(mac.HOST, username=mac.USER, password=mac.password(), timeout=45)
    try:
        client.open_sftp().put(str(mac.tarball(worktree=True)), f"{mac.REMOTE_HOME}/live-video-src.tgz")
        _, out, _ = client.exec_command(RUN)
        for line in out:
            print(line, end="", flush=True)
        return out.channel.recv_exit_status()
    finally:
        client.close()


if __name__ == "__main__":
    sys.exit(main())
