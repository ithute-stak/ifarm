"""Render the isolated Compose model without starting services or using real secrets."""

import json
import os
import shutil
import subprocess

import pytest


@pytest.mark.skipif(not shutil.which("docker"), reason="Compose is verified on GitHub")
def test_staging_configuration(tmp_path):
    fixture = tmp_path / "staging.env"
    fixture.touch()
    env = {
        "PATH": os.environ["PATH"],
        "HOME": str(tmp_path),
        "POSTGRES_PASSWORD": "disposable",
        "APP_PASSWORD": "fixture",
        "IFARM_OPEN_METEO": "1",
        "NEXT_PUBLIC_LAND_TILES": "disabled-example",
    }
    model = json.loads(
        subprocess.check_output(
            [
                "docker",
                "compose",
                "--env-file",
                str(fixture),
                "-f",
                "compose.yaml",
                "-f",
                "compose.staging.yaml",
                "config",
                "--format",
                "json",
            ],
            env=env,
        )
    )
    assert model["name"] == "ifarm-staging"
    services = model["services"]
    for name in ("database", "migrate", "api"):
        assert not services[name].get("ports")
    web = services["web"]
    (port,) = web["ports"]
    assert port["host_ip"] == "127.0.0.1" and str(port["published"]) == "3190"
    assert web["depends_on"]["api"]["condition"] == "service_healthy"
    assert not web["build"]["args"]["NEXT_PUBLIC_LAND_TILES"]
    assert services["api"]["environment"]["IFARM_OPEN_METEO"] == "0"
    assert all(
        v["name"].startswith("ifarm-staging_") for v in model["volumes"].values()
    )
