"""One local Kokoro performance. The supervisor never imports the inference runtime."""
import fcntl
import http.client
import json
import math
import os
from pathlib import Path
import re
import resource
import subprocess
import sys
import time

RATE = 24_000
MAX_SPEECH_FRAMES = 59 * RATE
MAX_TRACK_FRAMES = 210 * RATE
TIMEOUT = 165
LINUX = sys.platform.startswith("linux")
PROBE_TIMEOUT = 0.4
MIB_IN_KIB = 1024
MEMORY_EXIT = 20


def counters(path):
    return {fields[0].rstrip(":"): int(fields[1]) for line in Path(path).read_text().splitlines()
            if len(fields := line.split()) > 1 and fields[1].isdigit()}


class SwapPressure(MemoryError):
    pass


class SiteUnavailable(RuntimeError):
    pass


class MemoryGuard:
    """Track VM-wide swap activity across one-second samples for one recording."""

    def __init__(self, swap_out_kib):
        self.initial = self.previous = swap_out_kib
        self.heavy = False

    def check(self, available_kib, rss_kib, swap_out_kib):
        """Raise on unsafe readings, otherwise return whether to probe the site now."""
        if available_kib < 160 * MIB_IN_KIB or rss_kib > 1500 * MIB_IN_KIB:
            raise MemoryError("memory headroom exhausted")
        # A single reclaim burst can include unrelated pages. Probe immediately
        # on any activity, but stop on large, sustained or repeated bursts.
        delta = swap_out_kib - self.previous
        heavy = delta >= 8 * MIB_IN_KIB
        if (delta < 0 or delta >= 48 * MIB_IN_KIB or (heavy and self.heavy)
                or swap_out_kib - self.initial >= 96 * MIB_IN_KIB):
            raise SwapPressure("swap pressure")
        self.previous = swap_out_kib
        self.heavy = heavy
        return delta > 0 or available_kib < 256 * MIB_IN_KIB


def swap_out_kib():
    return counters("/proc/vmstat")["pswpout"] * os.sysconf("SC_PAGE_SIZE") // 1024


def responsive():
    # The scheduled Linux worker shares the machine with the public site.
    start = time.monotonic()
    connection = http.client.HTTPConnection("127.0.0.1", 8080, timeout=PROBE_TIMEOUT)
    try:
        connection.request("GET", "/", headers={"Connection": "close"})
        response = connection.getresponse()
        response.read()
        return response.status == 200 and time.monotonic() - start <= PROBE_TIMEOUT
    except (OSError, http.client.HTTPException):
        return False
    finally:
        connection.close()


def supervise(output):
    with open("record.lock", "a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        run_worker(output, lock.fileno())


def run_worker(output, lock_fd):
    command = [sys.executable, "-I", "-B", __file__, "--child", str(output)]
    environment = os.environ.copy()
    parent = os.getppid()
    deadline = time.monotonic() + TIMEOUT
    if LINUX:
        command = ["ionice", "-c", "3", *command]
        # Keep large, short-lived inference buffers out of the glibc heap so
        # freeing a passage can return its pages before the next allocation.
        environment["MALLOC_MMAP_THRESHOLD_"] = str(128 * 1024)
        baseline = swap_out_kib()
        memory = MemoryGuard(baseline)
        memory.check(counters("/proc/meminfo")["MemAvailable"], 0, baseline)
        if not responsive():
            raise SiteUnavailable("site unavailable")
    # The child inherits the lock even if the supervising process is terminated.
    with subprocess.Popen(command, env=environment, pass_fds=(lock_fd,)) as child:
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
                    probe_now = memory.check(counters("/proc/meminfo")["MemAvailable"], rss, swap_out_kib())
                    if (probe_now or tick % 2 == 1) and not responsive():
                        raise SiteUnavailable("site unavailable")
                tick += 1
                try:
                    child.wait(timeout=1)
                except subprocess.TimeoutExpired:
                    pass
            status = child.wait()
            if status == MEMORY_EXIT:
                raise MemoryError("inference allocation failed")
            if status != 0:
                raise RuntimeError("incomplete recording")
        finally:
            if child.poll() is None:
                child.kill()


def voice_language(voice, available):
    if voice not in available:
        raise ValueError("voice missing from installed model")
    # Kokoro encodes the English dialect in the voice ID.
    if voice.startswith(("am_", "af_")):
        return "en-us"
    if voice.startswith(("bm_", "bf_")):
        return "en-gb"
    raise ValueError("unsupported voice")


def speech_chunks(text, limit=110):
    # Bound each inference without changing the five turns on the playback clock.
    # Prefer sentence endings, then clauses. Never split a word for the target.
    def rank(i):
        # Prefer a substantial passage to a very short opening phrase.
        ending = text[:i].rstrip("\"'”’)]")
        sentence = ending.endswith((".", "?", "!"))
        clause = ending.endswith((",", ":", ";", "—"))
        return (i >= limit // 3, sentence, clause, i)

    text = text.strip()
    while len(text) > limit:
        breaks = (m.start() for m in re.finditer(r"\s+", text[:limit + 1]))
        cut = max(breaks, key=rank, default=None)
        if cut is None:
            boundary = re.search(r"\s+", text)
            if not boundary:
                break
            cut = boundary.start()
        yield text[:cut]
        text = text[cut:].lstrip()
    if text:
        yield text


def render_speech(engine, speech, language, frame_limit):
    import numpy as np

    parts = []
    for chunk in speech_chunks(speech["text"]):
        if frame_limit <= 0:
            raise ValueError("invalid speech duration")
        samples, rate = engine.create(chunk, voice=speech["voice"], speed=speech["speed"], lang=language)
        samples = samples.ravel()
        if rate != RATE or not 0 < len(samples) <= MAX_SPEECH_FRAMES or not np.isfinite(samples).all():
            raise ValueError("invalid samples")
        active = np.flatnonzero(np.abs(samples) > 0.0025)
        if not len(active):
            raise ValueError("silent passage")
        # Keep natural pauses and stop before synthesising another passage if the turn no longer fits.
        part = samples[max(0, active[0] - RATE // 16):active[-1] + RATE // 7]
        frame_limit -= len(part)
        if frame_limit < 0:
            raise ValueError("invalid speech duration")
        parts.append(part)
    if not parts:
        raise ValueError("empty speech")
    # Normalise once per intervention so the volume stays consistent across passages.
    audio = np.concatenate(parts)
    peak = np.max(np.abs(audio))
    if peak < 0.025:
        raise ValueError("silent speech")
    audio *= min(0.88 / peak, 0.09 / np.sqrt(np.mean(audio ** 2)))
    return audio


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
            pause = int(RATE * (0.7 if i == 3 else 0.45))
            remaining = MAX_TRACK_FRAMES - sum(frames) - pause
            audio = render_speech(engine, speech, languages[i], min(MAX_SPEECH_FRAMES, remaining))
            frames.append(len(audio) + pause)
            track.write(audio)
            track.write(np.zeros(pause, dtype=np.float32))
    usage = resource.getrusage(resource.RUSAGE_SELF)
    print(json.dumps(dict(frames=frames, bytes=output.stat().st_size,
                          cpuMilliseconds=math.ceil((usage.ru_utime + usage.ru_stime) * 1000))))


def recording_exit(output):
    # KokoroRenderer accepts this fixed set of codes. Never relay helper
    # tracebacks or input text to the CLI or the stored failure journal.
    try:
        supervise(output)
        return 0
    except SwapPressure:
        return 21
    except MemoryError:
        return MEMORY_EXIT
    except SiteUnavailable:
        return 22
    except TimeoutError:
        return 23
    except BlockingIOError:
        return 24
    except RuntimeError:
        return 25


if __name__ == "__main__":
    os.umask(0o077)
    if sys.argv[1] == "--child":
        # The child can hit its allocation limit before the next sample.
        try:
            render(Path(sys.argv[2]))
        except MemoryError:
            sys.exit(MEMORY_EXIT)
    else:
        sys.exit(recording_exit(Path(sys.argv[1])))
