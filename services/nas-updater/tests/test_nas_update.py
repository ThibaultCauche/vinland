"""Decisions de l'outil et retour en arriere, avec un vrai depot git mais sans
Docker ni reseau (FakeDeployment remplace le conteneur)."""

import subprocess
from datetime import UTC, datetime
from pathlib import Path

import nas_update
import pytest
from nas_update import Service, Source, State, UpdateError

WORKER = Service("download-worker", "http://127.0.0.1:1/healthz", busy_pattern="spotdl")
NOON = datetime(2026, 12, 28, 12, tzinfo=UTC)
REPO_FILES = {
    "Dockerfile": "FROM scratch\n",
    "server.py": "v2\n",
    "nouveau.py": "ajoute\n",
    "README.md": "doc\n",
    "docker-compose.yml": "du depot\n",
    "tests/test_x.py": "test\n",
}


class FakeDeployment:
    container = "vinland-download-worker"
    compose_service = "worker"
    image_name = "worker:latest"

    def __init__(self, source_dir: Path):
        self.service = WORKER
        self.source_dir = source_dir
        self.calls = []
        self.is_busy = False
        self.build_error = False
        # Le service repond tant que ce contenu n'est pas celui de server.py.
        self.broken_content = None

    def compose_run(self, *args):
        self.calls.append(args[0])
        if args[0] == "build" and self.build_error:
            raise UpdateError("construction impossible")

    def image_id(self):
        return "sha256:ancienne"

    def restarts(self):
        return 0

    def busy(self):
        return self.is_busy

    def answers(self):
        return (self.source_dir / "server.py").read_text() != self.broken_content


@pytest.fixture
def nas(tmp_path, monkeypatch):
    repo = tmp_path / "github"
    for name, content in REPO_FILES.items():
        path = repo / "services/download-worker" / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content)
    git = ["git", "-C", str(repo), "-c", "user.name=t", "-c", "user.email=t@t"]
    subprocess.run([*git, "init", "-q", "-b", "main"], check=True)
    subprocess.run([*git, "add", "."], check=True)
    subprocess.run([*git, "commit", "-q", "--no-gpg-sign", "-m", "x"], check=True)

    class Nas:
        source = Source(tmp_path / "depot.git", str(repo))
        state = State(tmp_path / "etat.json")
        directory = tmp_path / "nas"
        ci = "ok"

        def process(self, service=WORKER, apply=True, now=NOON):
            backups = tmp_path / "sauvegardes"
            return nas_update.process(
                service, self.source, [], self.state, backups, apply, now
            )

        def read(self, name):
            return (self.directory / name).read_text()

    nas = Nas()
    nas.tagged = []
    nas.source.refresh()
    nas.directory.mkdir()
    (nas.directory / "Dockerfile").write_text(REPO_FILES["Dockerfile"])
    (nas.directory / "server.py").write_text("v1\n")
    (nas.directory / "docker-compose.yml").write_text("mots de passe\n")
    nas.deployment = FakeDeployment(nas.directory)

    real_run = nas_update.run

    def fake_run(*args, **kwargs):
        if args[:3] == ("docker", "image", "tag"):
            nas.tagged.append(args[3:])
            return ""
        assert args[0] == "git", args
        return real_run(*args, **kwargs)

    monkeypatch.setattr(nas_update, "run", fake_run)
    monkeypatch.setattr(nas_update, "find_deployment", lambda *_: nas.deployment)
    monkeypatch.setattr(nas_update, "ci_state", lambda _: nas.ci)
    monkeypatch.setattr(nas_update, "HEALTH_TIMEOUT_SECONDS", 0.05)
    monkeypatch.setattr(nas_update, "HEALTH_STABLE_SECONDS", 0)
    monkeypatch.setattr(nas_update.time, "sleep", lambda _: None)
    return nas


def test_installe_sans_toucher_a_la_configuration(nas):
    assert "mis a jour" in nas.process()
    assert nas.read("server.py") == "v2\n"
    assert nas.read("nouveau.py") == "ajoute\n"
    assert nas.read("docker-compose.yml") == "mots de passe\n"
    assert not (nas.directory / "README.md").exists()
    assert not (nas.directory / "tests").exists()
    assert nas.deployment.calls == ["build", "up"]
    assert nas.state.pending == {}
    # Passage suivant : plus rien a faire, et pas un mot (cron).
    assert nas.process() == ""
    assert nas.deployment.calls == ["build", "up"]


def test_sans_apply_ne_change_rien(nas):
    assert "pret a installer" in nas.process(apply=False)
    assert nas.read("server.py") == "v1\n"
    assert nas.deployment.calls == []


@pytest.mark.parametrize("ci", ["rouge", "en cours"])
def test_attend_des_tests_verts(nas, ci):
    nas.ci = ci
    assert nas.process() == ""
    assert nas.read("server.py") == "v1\n"


def test_attend_la_fin_d_un_telechargement(nas):
    nas.deployment.is_busy = True
    assert nas.process() == ""
    assert nas.read("server.py") == "v1\n"


def test_respecte_les_heures(nas):
    relay = Service("download-worker", "", hours=(5, 8))
    assert nas.process(relay) == ""
    assert "mis a jour" in nas.process(relay, now=datetime(2026, 12, 28, 5, tzinfo=UTC))


def test_refuse_si_le_service_ne_repond_deja_plus(nas):
    nas.deployment.broken_content = "v1\n"
    with pytest.raises(UpdateError, match="avant la mise a jour"):
        nas.process()
    assert nas.read("server.py") == "v1\n"


@pytest.mark.parametrize("cause", ["demarrage", "construction"])
def test_retour_en_arriere_sans_nouvel_essai(nas, cause):
    if cause == "demarrage":
        nas.deployment.broken_content = "v2\n"
    else:
        nas.deployment.build_error = True
    with pytest.raises(UpdateError, match="ancienne version remise"):
        nas.process()
    assert nas.read("server.py") == "v1\n"
    assert not (nas.directory / "nouveau.py").exists()
    rescue = "vinland-secours/download-worker:precedente"
    assert nas.tagged == [("sha256:ancienne", rescue), (rescue, "worker:latest")]
    assert nas.state.pending == {}
    calls = list(nas.deployment.calls)
    assert nas.process() == ""
    assert nas.deployment.calls == calls


def test_retour_en_arriere_quand_chmod_est_refuse(nas, monkeypatch):
    """Dossiers partages de TrueNAS : chmod y est interdit, meme a root."""

    def refuse(*_, **__):
        raise PermissionError(1, "Operation not permitted")

    monkeypatch.setattr("os.chmod", refuse)
    nas.deployment.broken_content = "v2\n"
    with pytest.raises(UpdateError, match="ancienne version remise"):
        nas.process()
    assert nas.read("server.py") == "v1\n"


def test_reprend_apres_une_coupure(nas, tmp_path):
    """NAS eteint au milieu : fichiers copies mais image jamais construite."""

    def power_cut(*_):
        raise KeyboardInterrupt

    nas.deployment.compose_run = power_cut
    with pytest.raises(KeyboardInterrupt):
        nas.process()
    assert nas.read("server.py") == "v2\n"

    nas.deployment = FakeDeployment(nas.directory)
    nas.state = State(tmp_path / "etat.json")
    assert "interrompue" in nas.process()
    assert nas.read("server.py") == "v1\n"


def container(name, directory, **labels):
    prefix = "com.docker.compose."
    values = {
        "project": "p",
        "service": "app",
        "project.working_dir": str(directory),
        "project.config_files": f"{directory}/docker-compose.yml",
        **labels,
    }
    return {
        "Name": f"/{name}",
        "Config": {
            "Image": "p-app",
            "Labels": {prefix + k: v for k, v in values.items()},
        },
    }


def test_trouve_le_conteneur(tmp_path):
    (tmp_path / "Dockerfile").touch()
    others = [container("ix-navidrome-navidrome-1", "/x")]
    found = nas_update.find_deployment(
        WORKER, [*others, container("vinland-download-worker", tmp_path)]
    )
    assert found.source_dir == tmp_path
    assert found.compose[:4] == ["docker", "compose", "-p", "p"]

    with pytest.raises(UpdateError, match="aucun"):
        nas_update.find_deployment(WORKER, others)
    twice = [container(f"download_worker_{i}", tmp_path) for i in (1, 2)]
    with pytest.raises(UpdateError, match="download_worker_1, download_worker_2"):
        nas_update.find_deployment(WORKER, twice)


def test_trouve_le_dossier_dans_un_compose_commun(tmp_path):
    (tmp_path / "download-worker").mkdir()
    (tmp_path / "download-worker/Dockerfile").touch()
    info = container("vinland-download-worker-1", tmp_path, service="download-worker")
    found = nas_update.find_deployment(WORKER, [info])
    assert found.source_dir == tmp_path / "download-worker"


def run_container(**host):
    """Le relais tel que « docker run » l'a lance sur le NAS."""
    return {
        "Name": "/vinland-jam-relay",
        "Mounts": host.pop("Mounts", []),
        "Config": {
            "Env": ["PATH=/bin", "NAVIDROME_PASSWORD=a$b: 'c\""],
            "Cmd": None,
            "Entrypoint": ["/app/server"],
        },
        "HostConfig": {
            "NetworkMode": "bridge",
            "PortBindings": {"8765/tcp": [{"HostIp": "", "HostPort": "8765"}]},
            "RestartPolicy": {"Name": "always"},
            "ExtraHosts": ["host.docker.internal:host-gateway"],
            **host,
        },
    }


IMAGE = {"Config": {"Env": ["PATH=/bin"], "Entrypoint": ["/app/server"]}}


def test_reprend_les_reglages_de_docker_run():
    config = nas_update.compose_from_container("jam-relay", run_container(), IMAGE)
    assert config["services"]["jam-relay"] == {
        "build": ".",
        "container_name": "vinland-jam-relay",
        "restart": "always",
        "environment": {"NAVIDROME_PASSWORD": "a$$b: 'c\""},
        "ports": ["8765:8765/tcp"],
        "extra_hosts": ["host.docker.internal:host-gateway"],
    }


@pytest.mark.parametrize(
    "setting", [{"Mounts": [{"Source": "/x"}]}, {"NetworkMode": "host"}]
)
def test_refuse_de_perdre_un_reglage(setting):
    with pytest.raises(UpdateError, match="non pris en charge"):
        nas_update.compose_from_container("jam-relay", run_container(**setting), IMAGE)
