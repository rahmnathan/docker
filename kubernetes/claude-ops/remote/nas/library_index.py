"""Index existing media on the NAS (read-only). Run on the NAS:  ssh nas 'python3 -' < library_index.py

Prints JSON: audiobook folder names, movie titles (with location), and free space per movie disk.
Titles are normalized (lowercase, no extension, no "(YYYY)") so duplicates can be matched regardless of
year or of LocalMovies' .mp4 <-> .mkv conversion renaming.
"""
import json, os, re, shutil

ABS_ROOT = "/export/PersistentVolumes1/audiobookshelf-audiobookshelf-audiobooks-pvc-ad5bb197-dbee-4cc4-b5fb-cfc0de0f2ae1"
# Old PVC folder that ended up nested inside the library; its books are part of the library too.
ABS_NESTED = os.path.join(ABS_ROOT, "audiobookshelf-audiobookshelf-audiobooks-pvc-9d0f5a35-54a8-433e-8cb2-89d848c1ea60")
MOVIE_DISKS = [2, 3, 4, 5]  # LocalMedia1 lives on the NAS OS disk: never import there unless the user asks


def norm(title):
    t = re.sub(r"\.(mkv|mp4|avi|m4v)$", "", title, flags=re.I)
    t = re.sub(r"\s*\((19|20)\d{2}\)\s*", " ", t)
    return re.sub(r"[^a-z0-9]+", " ", t.lower()).strip()


audiobooks = []
for base in (ABS_ROOT, ABS_NESTED):
    if os.path.isdir(base):
        for name in os.listdir(base):
            path = os.path.join(base, name)
            if os.path.isdir(path) and not name.startswith(".") and path != ABS_NESTED:
                audiobooks.append({"title": name, "norm": norm(name), "path": path})

movies, disks = [], []
for n in [1, 2, 3, 4, 5]:
    d = f"/export/LocalMedia{n}/Movies"
    if not os.path.isdir(d):
        continue
    for name in os.listdir(d):
        if not name.startswith("."):
            movies.append({"title": name, "norm": norm(name), "path": os.path.join(d, name),
                           "is_dir": os.path.isdir(os.path.join(d, name))})
    if n in MOVIE_DISKS:
        disks.append({"disk": n, "movies_dir": d, "free_bytes": shutil.disk_usage(d).free})

print(json.dumps({"audiobooks": audiobooks, "movies": movies, "movie_disks": disks}))
