"""FunASR SenseVoiceSmall HTTP 服务"""
import io
import os
import tempfile
import uuid

from fastapi import FastAPI, File, HTTPException, UploadFile

app = FastAPI(title="funasr")
_model = None
_ASR_PUNC = None
_ASR_ITN = None


def get_model():
    global _model, _ASR_PUNC, _ASR_ITN
    if _model is None:
        from funasr import AutoModel

        _model = AutoModel(
            model="iic/SenseVoiceSmall",
            vad_model="fsmn-vad",
            vad_kwargs={"max_single_segment_time": 30000},
            device="cpu",
            disable_update=True,
        )
        _ASR_PUNC = "ct-punc"
        _ASR_ITN = "tn-en-tn"
    return _model


@app.get("/health")
def health():
    return {"status": "ok", "engine": "funasr-sensevoice"}


@app.post("/paraformer")
async def asr(audio: UploadFile = File(...)):
    data = await audio.read()
    if not data:
        raise HTTPException(400, "empty audio")
    suffix = os.path.splitext(audio.filename or "")[1] or ".wav"
    tmp = os.path.join(tempfile.gettempdir(), f"{uuid.uuid4().hex}{suffix}")
    try:
        with open(tmp, "wb") as f:
            f.write(data)
        m = get_model()
        res = m.generate(
            input=tmp,
            cache={},
            language="auto",
            use_itn=True,
            batch_size_s=60,
            merge_vad=True,
            merge_length_s=15,
        )
        text = "".join(r.get("text", "") for r in res or [])
        # 去掉 SenseVoice 的情感/事件标记，如 <|zh|><|NEUTRAL|>
        import re

        text = re.sub(r"<\|[^|]*\|>", "", text).strip()
        return {"engine": "SenseVoiceSmall", "text": text, "raw": res}
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(500, f"asr failed: {e}")
    finally:
        try:
            os.unlink(tmp)
        except OSError:
            pass
