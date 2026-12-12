# Publishes the index as a new release, index-<n>, and the repository's latest: index.json, the archives of all libraries, their source archives and SHA256SUMS. Only index.yml's
# publish job runs this, after every check.
#     publish.py <owner/repo> <index.json> <the folder from make_all.py>
# It's a draft until everything is in it and was downloaded again and compared. A release can't change once it's published, so nothing is added after. If something fails before, the
# draft is deleted, and nobody has seen anything. index.json gets `all` here, as only now the release's name is known, and with it the URLs.
# Give up after publishing only by failing: the release stays, and is either right or has to be followed by another.
import hashlib, json, os, re, shutil, subprocess, sys, tempfile, time, urllib.request

WAIT = float(os.environ.get("PUBLISH_WAIT", "20"))   # shorter in the test


def gh(*args, **more):
    r = subprocess.run(["gh", *args], stdout=subprocess.PIPE, text=True, **more)
    if r.returncode:
        raise RuntimeError(f"gh {' '.join(args[:4])} failed")
    return r.stdout.strip()


def sha256(path):
    with open(path, "rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def next_tag(repo):
    """Drafts have no tag yet but do hold a name, and an edit by name could reach one of them, so those count too."""
    tags = gh("api", "--paginate", f"repos/{repo}/git/matching-refs/tags/index-", "--jq", ".[].ref").split("\n")
    releases = gh("api", "--paginate", f"repos/{repo}/releases?per_page=100", "--jq", ".[].tag_name").split("\n")
    numbers = [int(found[1]) for name in tags + releases if (found := re.fullmatch(r"(?:refs/tags/)?index-(\d+)", name))]
    return f"index-{max(numbers, default=0) + 1}"


def gather(repo, tag, index_path, all_folder, to):
    """Puts everything that's to be published into one folder."""
    with open(os.path.join(all_folder, "all.json")) as f:
        result = json.load(f)
    for platform, item in result["platforms"].items():
        os.symlink(os.path.abspath(os.path.join(all_folder, platform, item["file"])), os.path.join(to, item["file"]))
    for item in result["sources"].values():
        os.symlink(os.path.abspath(os.path.join(all_folder, "sources", item["file"])), os.path.join(to, item["file"]))
    for item in [*result["platforms"].values(), *result["sources"].values()]:
        if sha256(os.path.join(to, item["file"])) != item["sha256"]:
            raise RuntimeError(f"{item['file']} isn't the one that was checked")
        item["url"] = f"https://github.com/{repo}/releases/download/{tag}/{item['file']}"
    with open(index_path) as f:
        index = json.load(f)
    index["all"] = result
    with open(os.path.join(to, "index.json"), "w") as f:
        json.dump(index, f, indent=1, sort_keys=True)
        f.write("\n")
    sums = "".join(f"{sha256(os.path.join(to, file))}  {file}\n" for file in sorted(os.listdir(to)))
    with open(os.path.join(to, "SHA256SUMS"), "w") as f:
        f.write(sums)
    return index


def notes(repo, index):
    count = len(index["libraries"])
    with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "LICENSE_NOTE.md"), encoding="utf-8") as f:
        licenses = f.read().strip()
    latest = f"https://github.com/{repo}/releases/latest/download"
    rows = "".join(f"| {platform} | [{item['file']}]({item['url']}) | {item['size'] / 1e6:.0f} MB |\n" for platform, item in sorted(index["all"]["platforms"].items()))
    return (f"**All {count} libraries in one download**, each in its newest released version. Unpack it beside your `main.jai`, and read `modules/README.md`.\n\n"
            f"{licenses}\n\n"
            f"| Platform | File | Size |\n|---|---|---|\n{rows}\n"
            "The `-source.tar.gz` files are the source of libraries under the LGPL and of some others. "
            "`SHA256SUMS` has the checksum of every file.\n\n"
            f"`index.json` lists every version of every library: each platform's URL, SHA-256 and size, its license, what it needs, and whether it's known to work with the official compiler. "
            f"The newest is always at {latest}/index.json")


def stable_url_serves(repo, path):
    base = os.environ.get("PUBLISH_STABLE") or f"https://github.com/{repo}/releases/latest/download/index.json"   # another for the test
    with open(path, "rb") as f:
        wanted = f.read()
    # Ten minutes. GitHub goes on serving the old one for a while: for index-11 that was more than two minutes, when this waited two and failed (run 48957272998).
    for _ in range(30):
        time.sleep(WAIT)
        try:
            with urllib.request.urlopen(base, timeout=120) as response:
                if response.read() == wanted:
                    return True
        except OSError as error:
            print(f"{base}: {error}")
    return False


def main():
    if len(sys.argv) != 4:
        sys.exit("usage: publish.py <owner/repo> <index.json> <the folder from make_all.py>")
    repo, index_path, all_folder = sys.argv[1:4]
    work = tempfile.mkdtemp()
    assets, back = os.path.join(work, "assets"), os.path.join(work, "back")
    os.makedirs(assets)
    tag = next_tag(repo)
    index = gather(repo, tag, index_path, all_folder, assets)
    tree = gh("api", f"repos/{repo}/git/trees", "-f", "tree[][path]=README.md", "-f", "tree[][mode]=100644", "-f", "tree[][type]=blob",
              "-f", f"tree[][content]=Anchor for release {tag} of jai-libs. It holds no source: the release's assets are the point.", "--jq", ".sha")
    anchor = gh("api", f"repos/{repo}/git/commits", "-f", f"message=Anchor for release {tag}", "-f", f"tree={tree}", "--jq", ".sha")
    draft = None
    try:
        draft = gh("api", f"repos/{repo}/releases", "-f", f"tag_name={tag}", "-f", f"target_commitish={anchor}", "-f", f"name=All libraries, and the package index ({tag})",
                   "-f", f"body={notes(repo, index)}", "-F", "draft=true", "--jq", ".id")
        files = sorted(os.listdir(assets))
        gh("release", "upload", tag, *(os.path.join(assets, file) for file in files), "-R", repo)
        gh("release", "download", tag, "-D", back, "-R", repo)
        if sorted(os.listdir(back)) != files:
            raise RuntimeError(f"the draft holds {sorted(os.listdir(back))}, not {files}")
        for file in files:
            if sha256(os.path.join(back, file)) != sha256(os.path.join(assets, file)):
                raise RuntimeError(f"{file} isn't in the draft as it was uploaded")
        print(f"The draft of {tag} has {len(files)} files, and they're right")
    except (RuntimeError, OSError) as error:
        print(f"::error::{tag} isn't published: {error}")
        if draft:
            # By its id, which can't be another release. It's still a draft: nothing has published it.
            if subprocess.run(["gh", "api", "-X", "DELETE", f"repos/{repo}/releases/{draft}"]).returncode:
                print(f"::error::And its draft can't be deleted. Nobody sees it, and the next index takes the next number: delete it by hand ({draft})")
            else:
                print("Its draft is deleted")
        sys.exit(1)
    try:
        gh("api", "-X", "PATCH", f"repos/{repo}/releases/{draft}", "-F", "draft=false", "-f", "make_latest=true", "--jq", ".html_url")
    except RuntimeError:
        # The answer can be lost after it was done, so the draft isn't deleted here: what's published must stay.
        sys.exit(f"::error::Publishing {tag} gave an error. Look whether it's out. If it's still a draft ({draft}), delete it and start a new run")
    latest = gh("api", f"repos/{repo}/releases/latest", "--jq", ".tag_name")
    if latest != tag:
        sys.exit(f"::error::{tag} is published, and {latest} is the latest release")
    if not stable_url_serves(repo, os.path.join(assets, "index.json")):
        sys.exit(f"::error::{tag} is published and the latest release, so don't publish it again. Only the address is late: after ten minutes releases/latest/download/index.json doesn't serve it")
    print(f"{tag} is published, and the stable URL serves it")
    shutil.rmtree(work)


main()
