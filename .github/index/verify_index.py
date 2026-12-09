# Checks index.json against what's really published: every URL resolves, every SHA-256 and size match, what a library needs is
# in the index, and a library's .tar.gz and .zip, where it has both, hold the same files. Usage: verify_index.py <index.json>
import hashlib, io, json, sys, tarfile, urllib.request, zipfile


def main():
    with open(sys.argv[1]) as f:
        index = json.load(f)
    problems = []
    downloads = {}

    def check(where, item):
        url = item["url"]
        if url not in downloads:
            try:
                with urllib.request.urlopen(url, timeout=600) as response:
                    downloads[url] = response.read()
            except Exception as error:
                problems.append(f"{where}: {url}: {error}")
                downloads[url] = None
        data = downloads[url]
        if data is None:
            return
        if len(data) != item["size"]:
            problems.append(f"{where}: {url} is {len(data)} bytes, not {item['size']}")
        digest = hashlib.sha256(data).hexdigest()
        if digest != item["sha256"]:
            problems.append(f"{where}: {url} has SHA-256 {digest}, not {item['sha256']}")

    def tree(data, zipped):
        if zipped:
            with zipfile.ZipFile(io.BytesIO(data)) as z:
                return {n: z.read(n) for n in z.namelist() if not n.endswith("/")}
        with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as t:
            return {m.name: t.extractfile(m).read() for m in t.getmembers() if m.isfile()}

    count = 0
    for name, library in index["libraries"].items():
        if library["latest"] not in library["versions"]:
            problems.append(f"{name}: latest {library['latest']} isn't listed")
        for version, entry in library["versions"].items():
            where = f"{name} {version}"
            for needed in entry["needs"] + entry["windows_needs"]:
                if needed not in index["libraries"]:
                    problems.append(f"{where} needs {needed}, which isn't in the index")
            for platform, item in entry["platforms"].items():
                check(f"{where} {platform}", item)
                count += 1
            if "source" in entry:
                check(f"{where} source", entry["source"])
                count += 1
            tar = entry["platforms"]["linux-x64"]["url"]
            zip_url = entry["platforms"]["windows-x64"]["url"]
            if tar.endswith("-any.tar.gz") and downloads.get(tar) and downloads.get(zip_url):
                if tree(downloads[tar], False) != tree(downloads[zip_url], True):
                    problems.append(f"{where}: its .tar.gz and .zip differ")
            downloads.clear() if len(downloads) > 40 else None
    print(f"{count} entries checked, {len(problems)} problems")
    if problems:
        print("\n".join(problems))
        sys.exit(1)


main()
