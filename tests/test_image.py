import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest


@unittest.skipUnless(sys.platform == "darwin", "Apple Vision")
class LocalImage(unittest.TestCase):
    def test_local_ocr_and_redaction(self):
        with TemporaryDirectory(dir=Path.cwd()) as folder:
            path = Path(folder) / "只读 图片.png"
            subprocess.run(["swift", "tests/text_sample.swift", path], check=True)
            before = path.read_bytes()
            output = subprocess.check_output(["swift", "scripts/recognize_image.swift", path])
            text = "".join(json.loads(output)).replace(" ", "")
            self.assertIn("本地文字识别", text)
            self.assertIn("CHECK86753", text)
            cmd = ["./wechat-local", "--image", path]
            stats = json.loads(subprocess.check_output(cmd))
            self.assertEqual(set(stats), {"source", "characters", "regions"})
            self.assertGreaterEqual(stats["characters"], 16)
            for opt in ["--show-text", "--follow"]:
                result = subprocess.run(cmd + [opt], capture_output=True)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(result.stdout, b"")
            self.assertEqual(path.read_bytes(), before)
            self.assertEqual(list(path.parent.iterdir()), [path])
