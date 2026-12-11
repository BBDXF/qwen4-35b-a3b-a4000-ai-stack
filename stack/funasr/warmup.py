"""构建期预热：下载 SenseVoiceSmall + VAD 模型（modelscope.cn 已验证可达）"""
from server import get_model

m = get_model()
print("warmup ok:", m)
