"""构建期预热：触发模型下载，保证镜像内模型就绪"""
import numpy as np

from server import run_ocr

img = np.full((64, 200, 3), 255, dtype=np.uint8)
import io

from PIL import Image

buf = io.BytesIO()
Image.fromarray(img).save(buf, format="PNG")
lines = run_ocr(buf.getvalue())
print(f"warmup ok, api lines={len(lines)}")
