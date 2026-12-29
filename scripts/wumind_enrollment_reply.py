"""Receive one short-lived encrypted action artifact from the same authorized actor."""
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import time
from zipfile import ZipFile


def api(path):
    return subprocess.run(["gh", "api", "repos/wuyong9494-lab/kriswu/actions/" + path],
                          check=True, capture_output=True, timeout=25).stdout


def receive():
    run = int(os.environ["GITHUB_RUN_ID"])
    original = json.loads(api(f"runs/{run}"))
    label = f"enrollment-reply-{run}"
    for _ in range(39):
        matches = json.loads(api("artifacts?name=" + label))["artifacts"]
        if not matches:
            time.sleep(10)
            continue
        if len(matches) != 1:
            raise ValueError()
        artifact = matches[0]
        other = json.loads(api("runs/" + str(int(artifact["workflow_run"]["id"]))))
        if (artifact["name"] != label or artifact["expired"] or artifact["size_in_bytes"] > 4096 or
                any(original[k] != other[k] for k in ("head_sha", "head_branch", "event", "workflow_id")) or
                original["event"] != "workflow_dispatch" or original["head_sha"] != os.environ["GITHUB_SHA"] or
                int(other["id"]) <= run or other["run_attempt"] != 1 or
                original["actor"]["id"] != other["actor"]["id"] or
                original["triggering_actor"]["id"] != other["triggering_actor"]["id"]):
            raise ValueError()
        if other["status"] != "completed":
            time.sleep(5)
            continue
        if other.get("conclusion") != "success":
            raise ValueError()
        archive = api("artifacts/" + str(int(artifact["id"])) + "/zip")
        with ZipFile(io.BytesIO(archive)) as zipped:
            if zipped.namelist() != ["encrypted.bin"] or zipped.getinfo("encrypted.bin").file_size != 384:
                raise ValueError()
            packet = zipped.read("encrypted.bin")
        with (Path(os.environ["RUNNER_TEMP"]) / "reply.bin").open("xb") as dest:
            dest.write(packet)
        return
    raise TimeoutError()


if __name__ == "__main__":
    try:
        receive()
    except Exception as exc:
        sys.exit("Testing enrollment not received (" + type(exc).__name__ + ").")
