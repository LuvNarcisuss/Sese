"""Package the fixed, local support document reproducibly."""
from pathlib import Path
from zipfile import ZIP_STORED, ZipFile, ZipInfo

root = Path(__file__).resolve().parents[1]
document = (root / "Configuration/Support/index.html").read_bytes()
with ZipFile(root / "App/CommunityContent/Support.zip", "w") as archive:
    entry = ZipInfo("index.html")
    entry.compress_type = ZIP_STORED
    archive.writestr(entry, document)
