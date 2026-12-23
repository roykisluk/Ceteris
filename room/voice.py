# /// script
# requires-python = ">=3.10,<3.13"
# dependencies = [  # torch 2.9.1 brings the CUDA 12 libraries that ctranslate2 needs too: one set, not two
#   "faster-whisper==1.2.1", "ctranslate2==4.9.4", "torch==2.9.1", "kokoro==0.9.4", "numpy",
#   "en-core-web-sm @ https://github.com/explosion/spacy-models/releases/download/en_core_web_sm-3.8.0/en_core_web_sm-3.8.0-py3-none-any.whl",
# ]
# ///
"""The room's ears and voice for a call (12-24): speech to text and text to speech, on this machine, with open models.

    uv run --script room/voice.py            # started by room/agent.py when a call starts; nobody runs it by hand
    pkill -f room/voice.py                   # stops it; the next call starts it again
    uv run --script room/voice.py FILE.wav   # a check: what it hears in a 16 kHz mono WAV, and how long it took

One process serves every room of this user over a Unix socket (~/.cache/ceteris/voice.sock) and ends by itself after
IDLE seconds without a word, so nothing stays on the GPU between calls. While it runs it holds ~/.gpu.lock (the lock other
GPU jobs here wait on); when another job holds it, or there is no NVIDIA GPU, it works on the CPU, slower.
Hearing: two Whisper turbo models, ivrit.ai's Hebrew fine-tune (it also keeps English terms inside a Hebrew sentence) and the
stock one, which also tells the two languages apart. Speaking: Kokoro, English only. Models come from Hugging Face on first use.
"""
import ctypes, fcntl, glob, os, sys, threading, time
from concurrent.futures import ThreadPoolExecutor
from multiprocessing.connection import Client, Listener

DIR = os.path.expanduser("~/.cache/ceteris")
SOCK = os.path.join(DIR, "voice.sock")
IDLE = 300
HE, EN = "ivrit-ai/whisper-large-v3-turbo-ct2", "turbo"  # the second is faster-whisper's own name for the stock model
VOICE = "af_heart"
NOISE = {"you", "thanks for watching", "thank you for watching"}  # what Whisper writes for a cough or a door


def pick(probs, last="en"):
    """Which of the two languages: the likelier, but a near tie (a short "ok") stays with the last one spoken."""
    p = dict(probs)
    he, en = p.get("he", 0.0), p.get("en", 0.0)
    return last if max(he, en) < 2 * min(he, en) else "he" if he > en else "en"


class Models:
    def __init__(self):
        self.lock = open(os.path.expanduser("~/.gpu.lock"), "a")
        try:
            fcntl.flock(self.lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            free = True
        except OSError:
            free = False
        if sys.platform == "linux":  # ctranslate2 opens cuBLAS and cuDNN by name: load torch's first
            import nvidia
            for lib in sorted(glob.glob(os.path.join(list(nvidia.__path__)[0], "cu[bd]*", "lib", "*.so*"))):
                try:
                    ctypes.CDLL(lib, mode=ctypes.RTLD_GLOBAL)
                except OSError:
                    pass
        import ctranslate2, numpy, torch
        from faster_whisper import WhisperModel
        from kokoro import KPipeline
        self.np = numpy
        gpu = free and ctranslate2.get_cuda_device_count() > 0 and torch.cuda.is_available()
        if not gpu:
            fcntl.flock(self.lock, fcntl.LOCK_UN)
        self.where = "GPU" if gpu else "CPU: the GPU is busy" if not free else "CPU"
        mac = sys.platform == "darwin"  # ctranslate2's Apple GPU backend: ten times the CPU's speed here
        self.where = "Mac GPU" if mac else self.where
        kw = dict(device="cuda", compute_type="float16") if gpu else dict(device="mps", compute_type="float16") if mac else dict(device="cpu", compute_type="int8", cpu_threads=8)
        with ThreadPoolExecutor() as go:  # side by side: the owner is waiting for the call to start
            he, en = go.submit(WhisperModel, HE, **kw), go.submit(WhisperModel, EN, **kw)
            self.tts = KPipeline(lang_code="a", repo_id="hexgrad/Kokoro-82M", device="cuda" if gpu else "cpu")
            self.stt = {"he": he.result(), "en": en.result()}
        self.ears, self.mouth = threading.Lock(), threading.Lock()
        list(self.say("I am ready to talk about the plot."))  # the first run of each is slow: done before the call starts
        for lang in self.stt:
            self.hear(numpy.zeros(16000, numpy.int16).tobytes(), lang)

    def hear(self, pcm, lang="", last="en", hint=""):
        """16 kHz mono PCM16 -> (text, language); lang "" lets the stock model choose between Hebrew and English."""
        a = self.np.frombuffer(pcm, self.np.int16).astype(self.np.float32) / 32768
        with self.ears:
            if not lang:
                lang = pick(self.stt["en"].detect_language(a)[2], last)
            segs, _ = self.stt[lang].transcribe(a, language=lang, beam_size=1, condition_on_previous_text=False, without_timestamps=True,
                                                hotwords=hint or None, no_speech_threshold=0.6)
            said = " ".join(s.text.strip() for s in segs if s.no_speech_prob < 0.8).strip()
            return "" if said.lower().strip(" .!") in NOISE else said, lang

    def say(self, text):
        """English text -> chunks of 24 kHz mono PCM16."""
        with self.mouth:
            for r in self.tts(text, voice=VOICE, speed=1.05):
                yield (r.audio.cpu().numpy().clip(-1, 1) * 32767).astype(self.np.int16).tobytes()


def serve():
    os.makedirs(DIR, mode=0o700, exist_ok=True)
    one = open(os.path.join(DIR, "voice.lock"), "w")
    try:
        fcntl.flock(one, fcntl.LOCK_EX | fcntl.LOCK_NB)  # two rooms calling at once start one of these
    except OSError:
        return
    m, seen = Models(), [time.time()]
    if os.path.exists(SOCK):
        os.unlink(SOCK)

    def client(c):
        try:
            while True:
                op, *args = c.recv()
                seen[0] = time.time()
                if op == "hear":
                    c.send(m.hear(*args))
                elif op == "say":
                    for chunk in m.say(*args):
                        c.send(chunk)
                    c.send(None)
                elif op == "wake":
                    m.hear(bytes(16000), "en")
                    c.send(None)
                else:  # "ping": also what keeps it up while a call is on
                    c.send(m.where)
        except (EOFError, OSError):
            c.close()

    def idle():
        while time.time() - seen[0] < IDLE:
            time.sleep(5)
        os.unlink(SOCK)
        os._exit(0)
    threading.Thread(target=idle, daemon=True).start()
    with Listener(SOCK, "AF_UNIX") as srv:
        print("ready", m.where, flush=True)
        while True:
            threading.Thread(target=client, args=(srv.accept(),), daemon=True).start()


if __name__ == "__main__":
    if len(sys.argv) > 1:
        import wave
        c = Client(SOCK)
        for f in sys.argv[1:]:
            with wave.open(f) as w:
                assert (w.getframerate(), w.getnchannels(), w.getsampwidth()) == (16000, 1, 2), "16 kHz mono 16-bit, please"
                pcm = w.readframes(w.getnframes())
            t = time.time()
            c.send(("hear", pcm))
            print(f"{os.path.basename(f)}: {len(pcm) / 32000:.1f} s of speech in {time.time() - t:.2f} s" if not (r := c.recv()) else
                  f"{os.path.basename(f)}: {len(pcm) / 32000:.1f} s of speech, heard in {time.time() - t:.2f} s: {r}")
        t = time.time()
        c.send(("say", "The two lines move together before the raise, and part after it."))
        n = first = 0
        while (b := c.recv()) is not None:
            first = first or time.time() - t
            n += len(b)
        print(f"spoke {n / 48000:.1f} s; the first sound after {first:.2f} s")
    else:
        serve()
