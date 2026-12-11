"""PaddleOCR HTTP 服务（兼容 PaddleOCR 3.x 与 2.x API）"""
import io
import os
import tempfile

from fastapi import FastAPI, File, HTTPException, UploadFile
from PIL import Image

app = FastAPI(title="paddleocr")
_ocr = None
_api = None  # "v3" | "v2"


def get_ocr():
    global _ocr, _api
    if _ocr is not None:
        return _ocr
    from paddleocr import PaddleOCR

    # 优先 3.x API（PP-OCRv5），失败则回退 2.x
    try:
        _ocr = PaddleOCR(
            use_doc_orientation_classify=False,
            use_doc_unwarping=False,
            use_textline_orientation=False,
            ocr_version="PP-OCRv5",
            lang="ch",
            device="cpu",
        )
        _api = "v3"
    except TypeError:
        _ocr = PaddleOCR(use_angle_cls=True, lang="ch", use_gpu=False)
        _api = "v2"
    return _ocr


def run_ocr(img_bytes: bytes) -> list:
    ocr = get_ocr()
    with tempfile.NamedTemporaryFile(suffix=".png", delete=False) as f:
        f.write(img_bytes)
        path = f.name
    try:
        if _api == "v3":
            results = ocr.predict(input=path)
            lines = []
            for res in results:
                texts = res.get("rec_texts", [])
                scores = res.get("rec_scores", [])
                polys = res.get("dt_polys", [])
                for t, s, poly in zip(texts, scores, polys):
                    try:
                        box = [[int(x), int(y)] for x, y in poly.tolist()]
                    except Exception:
                        box = []
                    lines.append({"text": str(t), "score": float(s), "box": box})
            return lines
        # v2: list of [ [box,(text,score)], ... ] 或 None
        raw = ocr.ocr(path, cls=True)
        lines = []
        for page in raw or []:
            for item in page or []:
                poly, (text, score) = item[0], item[1]
                try:
                    box = [[int(x), int(y)] for x, y in poly]
                except Exception:
                    box = []
                lines.append({"text": str(text), "score": float(score), "box": box})
        return lines
    finally:
        try:
            os.unlink(path)
        except OSError:
            pass


@app.get("/health")
def health():
    return {"status": "ok", "engine": "paddleocr"}


@app.post("/ocr")
async def ocr(file: UploadFile = File(...)):
    data = await file.read()
    if not data:
        raise HTTPException(400, "empty file")
    try:
        Image.open(io.BytesIO(data)).verify()
    except Exception as e:
        raise HTTPException(400, f"not a valid image: {e}")
    try:
        lines = run_ocr(data)
    except Exception as e:
        raise HTTPException(500, f"ocr failed: {e}")
    return {
        "engine": "paddleocr",
        "api": _api,
        "count": len(lines),
        "text": "\n".join(l["text"] for l in lines),
        "lines": lines,
    }
