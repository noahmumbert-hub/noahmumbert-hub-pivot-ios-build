"""Capture the actual Simulator while the focused planner suite runs."""
import signal
import subprocess
import sys
from pathlib import Path

video = Path("build/plan-next-stop.mp4")
recorder = subprocess.Popen([
    "xcrun", "simctl", "io", sys.argv[1], "recordVideo", "--codec=h264", "--force", str(video)
])
try:
    tests = subprocess.run(sys.argv[2:], check=False)
finally:
    if recorder.poll() is None:
        # simctl finalizes the movie on Ctrl-C.
        recorder.send_signal(signal.SIGINT)
    recorder.wait(timeout=45)
if not video.is_file() or not video.stat().st_size:
    raise SystemExit("Simulator recording is missing.")
sys.exit(tests.returncode)
