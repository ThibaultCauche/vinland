"""Mise a jour automatique des services Vinland du NAS depuis GitHub.

Lance regulierement par une tache cron de TrueNAS (voir README.md). Le NAS
vient chercher le code lui-meme : rien n'est ouvert vers Internet, et aucun
secret ne quitte le NAS.

Pour chaque service, si son code sur main differe de celui du NAS :
  1. la CI du commit doit etre verte ;
  2. le service actuel doit repondre (sinon impossible de savoir si la
     nouvelle version marche) et ne pas etre occupe ;
  3. les anciens fichiers sont sauvegardes, les nouveaux copies, l'image
     construite, puis le conteneur remplace ;
  4. si le service ne repond plus, anciens fichiers et ancienne image sont
     remis, et cette version n'est plus reessayee.

docker-compose.yml et .env du NAS (mots de passe, volumes) ne sont jamais
touches.

  python3 nas_update.py            # montre l'etat, ne change rien
  python3 nas_update.py --apply    # met a jour ce qui doit l'etre
  python3 nas_update.py --adopter jam-relay
      # une seule fois, pour un conteneur lance avec « docker run » : le
      # relance avec docker compose et les memes reglages

Aucune dependance : le Python de TrueNAS suffit. N'affiche rien avec --apply
quand il n'y a rien a faire, pour que cron n'envoie un message que si quelque
chose s'est passe.
"""

import argparse
import fcntl
import json
import re
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.request
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path

REPO = "ThibaultCauche/vinland"
# Jobs de ci.yml qui doivent tous etre verts sur le commit a installer.
REQUIRED_CHECKS = ("app", "relay", "services")

# Fichiers du depot qui ne vont pas sur le NAS : la configuration y est
# propre, et tests/documentation n'y servent pas.
SKIPPED_NAMES = {"README.md", ".env", "docker-compose.yml", "compose.yml"}
SKIPPED_DIRS = {"tests", "test"}

HEALTH_TIMEOUT_SECONDS = 90
# Le service doit rester debout ce temps-la : un conteneur qui plante en
# boucle repond parfois juste apres chaque redemarrage.
HEALTH_STABLE_SECONDS = 10
KEPT_BACKUPS = 5


@dataclass(frozen=True)
class Service:
    name: str
    health_url: str
    # Le relais ne connait que /jam : toute reponse HTTP prouve qu'il tourne.
    any_status: bool = False
    # Processus visibles dans le conteneur pendant un travail a ne pas couper.
    busy_pattern: str = ""
    # Heures (locales, debut inclus, fin exclue) ou une coupure est acceptable.
    hours: tuple[int, int] | None = None


SERVICES = (
    Service("avatar-server", "http://127.0.0.1:8085/healthz"),
    Service("share-inbox", "http://127.0.0.1:8086/healthz"),
    Service(
        "download-worker",
        "http://127.0.0.1:8090/healthz",
        busy_pattern=r"spotdl|yt-dlp|ffmpeg|loudness\.py",
    ),
    # Redemarrer le relais coupe les Jams et les soirees : tot le matin.
    Service("jam-relay", "http://127.0.0.1:8765/", any_status=True, hours=(5, 8)),
)


class UpdateError(Exception):
    """Probleme a montrer tel quel, sans trace Python."""


def run(*args, cwd=None, binary=False):
    result = subprocess.run(args, cwd=cwd, capture_output=True, check=False)
    if result.returncode != 0:
        detail = (result.stderr or result.stdout).decode(errors="replace").strip()
        raise UpdateError(f"« {' '.join(args[:4])} » a echoue : {detail[-1500:]}")
    return result.stdout if binary else result.stdout.decode(errors="replace")


# --- Code sur GitHub ------------------------------------------------------


class Source:
    """Copie locale du depot, reservee a cet outil."""

    def __init__(self, path: Path, url: str):
        self.path = path
        self.url = url
        self.commit = ""

    def refresh(self):
        # Sans effet si le depot existe, le repare s'il est incomplet.
        run("git", "init", "--quiet", "--bare", str(self.path))
        self._git("fetch", "--quiet", "--depth=1", self.url, "refs/heads/main")
        self.commit = self._git("rev-parse", "FETCH_HEAD").strip()

    def _git(self, *args, binary=False):
        return run("git", "--git-dir", str(self.path), *args, binary=binary)

    def tree(self, service: str) -> str:
        return self._git("rev-parse", f"{self.commit}:services/{service}").strip()

    def files(self, service: str) -> dict[str, bytes]:
        root = f"services/{service}/"
        listing = self._git("ls-tree", "-r", "-z", self.commit, root)
        files = {}
        for entry in filter(None, listing.split("\0")):
            meta, path = entry.split("\t", 1)
            mode, kind, blob = meta.split()
            relative = Path(path[len(root) :])
            if kind != "blob" or mode == "120000":
                continue
            if relative.name in SKIPPED_NAMES or relative.parts[0] in SKIPPED_DIRS:
                continue
            files[str(relative)] = self._git("cat-file", "blob", blob, binary=True)
        return files


def ci_state(commit: str) -> str:
    """« ok », « en cours » ou « rouge » pour la CI de ce commit."""
    url = (
        f"https://api.github.com/repos/{REPO}/commits/{commit}/check-runs?per_page=100"
    )
    request = urllib.request.Request(url, headers={"User-Agent": "nas-updater"})
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            runs = json.load(response)["check_runs"]
    except (OSError, ValueError, KeyError) as error:
        raise UpdateError(f"etat des tests GitHub illisible : {error}") from error
    results = {}
    for check in runs:
        # Un nom peut apparaitre deux fois si la CI a ete relancee : seul le
        # dernier passage compte.
        if check["app"]["slug"] == "github-actions":
            previous = results.get(check["name"])
            if previous is None or check["id"] > previous["id"]:
                results[check["name"]] = check
    states = [results.get(name) for name in REQUIRED_CHECKS]
    if any(s is None or s["status"] != "completed" for s in states):
        return "en cours"
    return "ok" if all(s["conclusion"] == "success" for s in states) else "rouge"


# --- Conteneurs du NAS ----------------------------------------------------


@dataclass
class Deployment:
    """Un service tel qu'il tourne sur le NAS."""

    service: Service
    container: str
    source_dir: Path
    compose: list[str]
    compose_service: str
    image_name: str

    def compose_run(self, *args):
        return run(*self.compose, *args)

    def image_id(self) -> str:
        return inspect(self.container)["Image"]

    def restarts(self) -> int:
        return inspect(self.container)["RestartCount"]

    def answers(self) -> bool:
        if not inspect(self.container)["State"]["Running"]:
            return False
        try:
            with urllib.request.urlopen(self.service.health_url, timeout=5) as reply:
                return self.service.any_status or reply.status == 200
        except urllib.error.HTTPError:
            return self.service.any_status
        except OSError:
            return False

    def busy(self) -> bool:
        pattern = self.service.busy_pattern
        return bool(pattern) and bool(
            re.search(pattern, run("docker", "top", self.container))
        )


def inspect(container: str) -> dict:
    return json.loads(run("docker", "inspect", "--type=container", container))[0]


def find_container(service: Service, containers: list[dict]) -> dict:
    def matches(info: dict) -> bool:
        labels = info["Config"]["Labels"] or {}
        candidates = (
            info["Name"],
            labels.get("com.docker.compose.service", ""),
            Path(labels.get("com.docker.compose.project.working_dir", "")).name,
        )
        return any(service.name in c.replace("_", "-") for c in candidates)

    found = [c for c in containers if matches(c)]
    if len(found) != 1:
        names = ", ".join(c["Name"].lstrip("/") for c in found) or "aucun"
        raise UpdateError(f"un seul conteneur attendu, trouve : {names}")
    return found[0]


def find_deployment(service: Service, containers: list[dict]) -> Deployment:
    """Retrouve le conteneur du service et son dossier compose."""
    info = find_container(service, containers)
    name = info["Name"].lstrip("/")
    labels = info["Config"]["Labels"] or {}
    prefix = "com.docker.compose."
    try:
        project = labels[prefix + "project"]
        directory = Path(labels[prefix + "project.working_dir"])
        configs = labels[prefix + "project.config_files"].split(",")
        compose_service = labels[prefix + "service"]
    except KeyError:
        raise UpdateError(
            f"{name} n'a pas ete lance avec docker compose "
            f"(voir --adopter {service.name})"
        ) from None

    if info["Config"]["Image"].startswith("sha256:"):
        # Sans nom d'image, impossible de remettre l'ancienne en cas d'echec.
        raise UpdateError(f"l'image de {name} n'a pas de nom")
    source_dir = next(
        (
            d
            for d in (directory / service.name, directory)
            if (d / "Dockerfile").is_file()
        ),
        None,
    )
    if source_dir is None:
        raise UpdateError(f"pas de Dockerfile dans {directory}")
    compose = ["docker", "compose", "-p", project, "--project-directory"]
    compose.append(str(directory))
    for config in configs:
        compose += ["-f", config]
    return Deployment(
        service, name, source_dir, compose, compose_service, info["Config"]["Image"]
    )


def list_containers() -> list[dict]:
    ids = run("docker", "ps", "--all", "--quiet").split()
    return json.loads(run("docker", "inspect", "--type=container", *ids)) if ids else []


def wait_healthy(deployment: Deployment) -> bool:
    deadline = time.monotonic() + HEALTH_TIMEOUT_SECONDS
    while time.monotonic() < deadline:
        if deployment.answers():
            before = deployment.restarts()
            time.sleep(HEALTH_STABLE_SECONDS)
            return deployment.answers() and deployment.restarts() == before
        time.sleep(2)
    return False


# Les dossiers partages de TrueNAS refusent chmod, meme a root : les copies se
# font avec copyfile (contenu seul), jamais copy ou copy2.

# --- Mise a jour ----------------------------------------------------------


class State:
    """Ce qui doit survivre entre deux passages, dans un seul fichier JSON.

    failed  : service -> version (arbre git) a ne plus reessayer
    pending : service -> installation commencee ; encore la au passage suivant
              si le NAS s'est arrete au milieu
    """

    def __init__(self, path: Path):
        self.path = path
        data = json.loads(path.read_text()) if path.exists() else {}
        self.failed: dict[str, str] = data.get("failed", {})
        self.pending: dict[str, dict] = data.get("pending", {})

    def save(self):
        temporary = self.path.with_suffix(".tmp")
        temporary.write_text(
            json.dumps({"failed": self.failed, "pending": self.pending}, indent=2)
        )
        temporary.replace(self.path)


def changed_files(directory: Path, files: dict[str, bytes]) -> list[str]:
    def differs(name: str) -> bool:
        path = directory / name
        return not path.is_file() or path.read_bytes() != files[name]

    return sorted(name for name in files if differs(name))


def restore(deployment: Deployment, pending: dict):
    """Remet les fichiers et l'image d'avant, puis relance le conteneur."""
    backup = Path(pending["backup"])
    for name in pending["files"]:
        saved, target = backup / name, deployment.source_dir / name
        if saved.is_file():
            shutil.copyfile(saved, target)
        else:
            target.unlink(missing_ok=True)
    # Reutiliser l'ancienne image plutot que reconstruire : une reconstruction
    # retelechargerait des dependances qui ont pu changer entre-temps.
    run("docker", "image", "tag", pending["image"], deployment.image_name)
    deployment.compose_run(
        "up", "-d", "--no-build", "--no-deps", deployment.compose_service
    )


def install(deployment, files, changed, tree, state, backups: Path):
    name = deployment.service.name
    backup = backups / name / datetime.now().astimezone().strftime("%Y-%m-%d_%H%M%S")
    backup.mkdir(parents=True)
    for file in changed:
        current = deployment.source_dir / file
        if current.is_file():
            (backup / file).parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(current, backup / file)
    # Docker peut effacer l'ancienne image des que la nouvelle prend son nom :
    # un second nom la garde jusqu'a la mise a jour suivante.
    rescue_image = f"vinland-secours/{name}:precedente"
    run("docker", "image", "tag", deployment.image_id(), rescue_image)
    pending = {
        "backup": str(backup),
        "files": changed,
        "image": rescue_image,
        "tree": tree,
    }
    state.pending[name] = pending
    state.save()

    try:
        for file in changed:
            target = deployment.source_dir / file
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(files[file])
        deployment.compose_run("build", deployment.compose_service)
        deployment.compose_run("up", "-d", "--no-deps", deployment.compose_service)
        if not wait_healthy(deployment):
            raise UpdateError("le service ne repond plus avec la nouvelle version")
    except (UpdateError, OSError) as error:
        roll_back(deployment, state)
        raise UpdateError(f"{error}\n  -> ancienne version remise") from error

    del state.pending[name]
    state.failed.pop(name, None)
    state.save()
    for old in sorted((backups / name).iterdir())[:-KEPT_BACKUPS]:
        shutil.rmtree(old)


def roll_back(deployment: Deployment, state: State):
    name = deployment.service.name
    pending = state.pending[name]
    state.failed[name] = pending["tree"]
    state.save()
    restore(deployment, pending)
    if not wait_healthy(deployment):
        raise UpdateError(
            "ATTENTION : le service ne repond pas non plus avec l'ancienne "
            f"version, a regarder a la main (fichiers : {pending['backup']})"
        )
    del state.pending[name]
    state.save()


# --- Passage de « docker run » a docker compose ----------------------------


def compose_from_container(name: str, info: dict, image: dict) -> dict:
    """Configuration compose equivalente a un conteneur lance a la main.

    Refuse tout reglage qu'elle ne sait pas reprendre, plutot que de le perdre.
    """
    config, host = info["Config"], info["HostConfig"]
    unsupported = [
        label
        for label, present in (
            ("volumes", info["Mounts"]),
            ("reseau", host["NetworkMode"] not in ("default", "bridge")),
            ("commande", config["Cmd"] != image["Config"].get("Cmd")),
            ("entree", config["Entrypoint"] != image["Config"].get("Entrypoint")),
        )
        if present
    ]
    if unsupported:
        raise UpdateError(f"reglages non pris en charge : {', '.join(unsupported)}")

    inherited = set(image["Config"].get("Env") or [])
    environment = {}
    for line in config["Env"] or []:
        if line not in inherited:
            key, _, value = line.partition("=")
            environment[key] = value.replace("$", "$$")  # « $ » est special
    ports = [
        f"{binding['HostIp'] + ':' if binding['HostIp'] else ''}"
        f"{binding['HostPort']}:{container_port}"
        for container_port, bindings in (host["PortBindings"] or {}).items()
        for binding in bindings
    ]
    restart = host["RestartPolicy"]["Name"]
    return {
        "services": {
            name: {
                "build": ".",
                "container_name": info["Name"].lstrip("/"),
                "restart": restart if restart not in ("", "no") else "unless-stopped",
                "environment": environment,
                "ports": ports,
                "extra_hosts": host["ExtraHosts"] or [],
            }
        }
    }


def adopt(service: Service, source: Source, containers: list[dict], base: Path) -> str:
    """Relance un conteneur « docker run » avec docker compose.

    L'ancien conteneur est garde, arrete, et relance en cas de probleme.
    """
    info = find_container(service, containers)
    if "com.docker.compose.project" in (info["Config"]["Labels"] or {}):
        return "deja gere par docker compose, rien a faire"
    container = info["Name"].lstrip("/")
    directory = base / service.name
    compose_file = directory / "docker-compose.yml"
    if compose_file.exists():
        raise UpdateError(f"{compose_file} existe deja, rien n'est change")
    image = json.loads(run("docker", "image", "inspect", info["Image"]))[0]
    config = compose_from_container(service.name, info, image)
    compose = ["docker", "compose", "-p", f"vinland-{service.name}"]
    compose += ["--project-directory", str(directory), "-f", str(compose_file)]
    deployment = Deployment(service, container, directory, compose, service.name, "")
    if not deployment.answers():
        raise UpdateError(f"{service.health_url} ne repond pas, rien n'est change")

    old = f"vinland-ancien-{service.name.replace('-', '')}"
    if any(c["Name"] == f"/{old}" for c in containers):
        raise UpdateError(f"le conteneur {old} existe deja, rien n'est change")
    renamed = False
    try:
        for file, content in source.files(service.name).items():
            target = directory / file
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(content)
        # Du JSON est du YAML valide, sans piege de guillemets.
        compose_file.write_text(json.dumps(config, indent=2) + "\n")
        deployment.compose_run("build")
        run("docker", "stop", container)
        run("docker", "rename", container, old)
        renamed = True
        deployment.compose_run("up", "-d")
        if not wait_healthy(deployment):
            raise UpdateError("le service ne repond pas avec docker compose")
    except (UpdateError, OSError) as error:
        if renamed:
            # Meme nom et meme port : le nouveau doit partir avant l'ancien.
            subprocess.run([*compose, "down"], capture_output=True, check=False)
            run("docker", "rename", old, container)
        run("docker", "start", container)
        compose_file.unlink(missing_ok=True)
        raise UpdateError(f"{error}\n  -> ancien conteneur relance") from error
    return (
        f"relance avec docker compose dans {directory}, repond "
        f"(ancien conteneur garde, arrete : {old})"
    )


def process(service, source, containers, state, backups, apply, now) -> str:
    """Traite un service ; renvoie la phrase qui decrit le resultat."""
    deployment = find_deployment(service, containers)
    if service.name in state.pending:
        if not apply:
            return "installation interrompue, sera annulee au prochain passage"
        roll_back(deployment, state)
        return "installation interrompue la derniere fois : ancienne version remise"

    files = source.files(service.name)
    if "Dockerfile" not in files:
        raise UpdateError("pas de Dockerfile sur GitHub")
    changed = changed_files(deployment.source_dir, files)
    where = f"{deployment.container}, {deployment.source_dir}"
    if not changed:
        if apply:
            return ""
        health = "repond" if deployment.answers() else "NE REPOND PAS"
        return f"a jour, {health} ({where})"

    tree = source.tree(service.name)
    summary = f"{len(changed)} fichier(s) a changer : {', '.join(changed)} ({where})"
    if state.failed.get(service.name) == tree:
        return "" if apply else f"version deja essayee sans succes ; {summary}"
    ci = ci_state(source.commit)
    if ci != "ok":
        return "" if apply else f"tests GitHub : {ci} ; {summary}"
    if not deployment.answers():
        raise UpdateError(
            f"{service.health_url} ne repond pas avant la mise a jour, rien n'est change"
        )
    if service.hours and not service.hours[0] <= now.hour < service.hours[1]:
        start, end = service.hours
        return "" if apply else f"attend entre {start} h et {end} h ; {summary}"
    if deployment.busy():
        return "" if apply else f"occupe, attend la fin ; {summary}"
    if not apply:
        return f"pret a installer ; {summary}"
    install(deployment, files, changed, tree, state, backups)
    return f"mis a jour ({source.commit[:7]}) : {', '.join(changed)}"


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Met a jour les services Vinland")
    parser.add_argument("--apply", action="store_true", help="installer vraiment")
    parser.add_argument(
        "--adopter",
        choices=[service.name for service in SERVICES],
        help="passer un conteneur « docker run » a docker compose",
    )
    parser.add_argument(
        "--dir",
        type=Path,
        default=Path(__file__).resolve().parent / "donnees",
        help="etat et sauvegardes",
    )
    parser.add_argument(
        "--cache",
        type=Path,
        # git a besoin de chmod, refuse dans les dossiers partages. /run est en
        # memoire et reserve a root ; perdu au redemarrage, retelecharge apres.
        default=Path("/run/vinland-maj"),
        help="copie du depot GitHub",
    )
    parser.add_argument("--repo-url", default=f"https://github.com/{REPO}.git")
    options = parser.parse_args(argv)
    options.dir.mkdir(parents=True, exist_ok=True)

    with open(options.dir / "verrou", "w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return 0  # le passage precedent n'est pas fini

        failures = 0
        try:
            options.cache.mkdir(parents=True, exist_ok=True)
            source = Source(options.cache / "depot.git", options.repo_url)
            source.refresh()
            containers = list_containers()
            state = State(options.dir / "etat.json")
        except (UpdateError, OSError, ValueError) as error:
            print(f"Vinland : {error}")
            return 1
        if options.adopter:
            service = next(s for s in SERVICES if s.name == options.adopter)
            try:
                base = Path(__file__).resolve().parent
                message = adopt(service, source, containers, base)
            except (UpdateError, OSError) as error:
                print(f"{service.name} : ECHEC, {error}")
                return 1
            print(f"{service.name} : {message}")
            return 0
        for service in SERVICES:
            try:
                message = process(
                    service,
                    source,
                    containers,
                    state,
                    options.dir / "sauvegardes",
                    options.apply,
                    datetime.now().astimezone(),
                )
            except (UpdateError, OSError) as error:
                message = f"ECHEC, {error}"
                failures += 1
            if message:
                print(f"{service.name} : {message}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
