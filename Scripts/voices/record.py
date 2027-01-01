"""One local Kokoro performance. The supervisor never imports the inference runtime."""
import fcntl
import http.client
import json
import math
import os
from pathlib import Path
import resource
import subprocess
import sys
import time

RATE = 24_000
TIMEOUT = 165
LINUX = sys.platform.startswith("linux")


def counters(path):
    return {fields[0].rstrip(":"): int(fields[1]) for line in Path(path).read_text().splitlines()
            if len(fields := line.split()) > 1 and fields[1].isdigit()}


def memory_safe(available_kib, rss_kib, swapped_kib):
    return available_kib >= 160 * 1024 and rss_kib <= 1500 * 1024 and swapped_kib <= 16 * 1024


def responsive():
    # The scheduled Linux worker shares the machine with the public site.
    connection = http.client.HTTPConnection("127.0.0.1", 8080, timeout=0.4)
    try:
        connection.request("GET", "/", headers={"Connection": "close"})
        response = connection.getresponse()
        response.read()
        return response.status == 200
    except (OSError, http.client.HTTPException):
        return False
    finally:
        connection.close()


def supervise(output):
    lock = open("record.lock", "a")
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    command = [sys.executable, "-I", "-B", __file__, "--child", str(output)]
    parent = os.getppid()
    deadline = time.monotonic() + TIMEOUT
    if LINUX:
        command = ["ionice", "-c", "3", *command]
        initial = counters("/proc/vmstat")["pswpout"]
        if not responsive():
            raise RuntimeError("site unavailable")
    # The child inherits the lock even if the supervising process is terminated.
    with subprocess.Popen(command, pass_fds=(lock.fileno(),)) as child:
        try:
            tick = 0
            while child.poll() is None:
                if os.getppid() != parent or time.monotonic() >= deadline:
                    raise TimeoutError()
                if LINUX:
                    try:
                        rss = counters(f"/proc/{child.pid}/status").get("VmRSS", 0)
                    except FileNotFoundError:
                        break
                    swapped = (counters("/proc/vmstat")["pswpout"] - initial) * os.sysconf("SC_PAGE_SIZE") // 1024
                    if not memory_safe(counters("/proc/meminfo")["MemAvailable"], rss, swapped):
                        raise MemoryError()
                    if tick % 4 == 3 and not responsive():
                        raise RuntimeError("site unavailable")
                tick += 1
                try:
                    child.wait(timeout=1)
                except subprocess.TimeoutExpired:
                    pass
            if child.wait() != 0:
                raise RuntimeError("incomplete recording")
        finally:
            if child.poll() is None:
                child.kill()
            lock.close()


def voice_language(voice, available):
    if voice not in available:
        raise ValueError("voice missing from installed model")
    # Kokoro encodes the English dialect in the voice ID.
    if voice.startswith(("am_", "af_")):
        return "en-us"
    if voice.startswith(("bm_", "bf_")):
        return "en-gb"
    raise ValueError("unsupported voice")


def render(output):
    os.nice(19)
    resource.setrlimit(resource.RLIMIT_CPU, (TIMEOUT, TIMEOUT))
    if LINUX:
        os.sched_setaffinity(0, {max(os.sched_getaffinity(0))})
        resource.setrlimit(resource.RLIMIT_AS, (2500 << 20, 2500 << 20))
    import numpy as np
    import onnxruntime as ort
    import soundfile as sf
    from kokoro_onnx import Kokoro

    speeches = json.load(sys.stdin)["speeches"]
    if len(speeches) != 5:
        raise ValueError("incomplete sitting")
    ort.disable_telemetry_events()
    options = ort.SessionOptions()
    options.intra_op_num_threads = options.inter_op_num_threads = 1
    options.enable_cpu_mem_arena = options.enable_mem_pattern = False
    options.add_session_config_entry("session.intra_op.allow_spinning", "0")
    session = ort.InferenceSession("kokoro-v1.0.int8.onnx", sess_options=options, providers=["CPUExecutionProvider"])
    engine = Kokoro.from_session(session, "voices-v1.0.bin")
    # Check the entire cast before spending CPU time on the first speech.
    available = engine.get_voices()
    languages = [voice_language(speech["voice"], available) for speech in speeches]
    frames = []
    # A single gapless file avoids a network or decoder restart between speakers.
    with sf.SoundFile(output, mode="x", samplerate=RATE, channels=1, format="MP3",
                      compression_level=0.6, bitrate_mode="CONSTANT") as track:
        for i, speech in enumerate(speeches):
            audio, rate = engine.create(speech["text"], voice=speech["voice"],
                                        speed=speech["speed"], lang=languages[i])
            audio = audio.flatten()
            if rate != RATE or not 0 < len(audio) <= 59 * RATE or not np.isfinite(audio).all():
                raise ValueError("invalid samples")
            peak = np.max(np.abs(audio))
            if peak < 0.025:
                raise ValueError("silent speech")
            active = np.flatnonzero(np.abs(audio) > 0.0025)
            audio = audio[max(0, active[0] - RATE // 16):active[-1] + RATE // 7]
            audio *= min(0.88 / peak, 0.09 / np.sqrt(np.mean(audio ** 2)))
            pause = int(RATE * (0.7 if i == 3 else 0.45))
            frames.append(len(audio) + pause)
            if sum(frames) > 210 * RATE:
                raise ValueError("recording too long")
            track.write(audio)
            track.write(np.zeros(pause, dtype=np.float32))
    usage = resource.getrusage(resource.RUSAGE_SELF)
    print(json.dumps(dict(frames=frames, bytes=output.stat().st_size,
                          cpuMilliseconds=math.ceil((usage.ru_utime + usage.ru_stime) * 1000))))


if __name__ == "__main__":
    os.umask(0o077)
    if sys.argv[1] == "--child":
        render(Path(sys.argv[2]))
    else:
        supervise(Path(sys.argv[1]))
