"""Create / delete an S3 bucket with the AWS CLI.

Why: the Learner Lab service control policy denies s3:GetBucketObjectLockConfiguration,
which the Terraform aws_s3_bucket resource calls on every read. So only the bucket
itself is created here; every setting (versioning, encryption, public access block,
lifecycle, policy) is a normal Terraform resource. See docs/adr/0005-lab-bucket.md.

usage: python bucket.py "create|destroy <bucket> <region> [Key=Value ...]"
"""

import json
import subprocess
import sys
import tempfile


def aws(*args: str, check: bool = True) -> subprocess.CompletedProcess:
    return subprocess.run(["aws", *args, "--output", "json"], capture_output=True, text=True, check=check)  # noqa: S603,S607


def create(bucket: str, region: str, tags: list[str]) -> None:
    if aws("s3api", "head-bucket", "--bucket", bucket, check=False).returncode == 0:
        print(f"bucket {bucket} already exists")
    else:
        args = ["s3api", "create-bucket", "--bucket", bucket, "--region", region]
        if region != "us-east-1":
            args += ["--create-bucket-configuration", f"LocationConstraint={region}"]
        aws(*args)
        aws("s3api", "wait", "bucket-exists", "--bucket", bucket)
        print(f"created bucket {bucket}")
    if tags:
        tag_set = [{"Key": k, "Value": v} for k, v in (t.split("=", 1) for t in tags)]
        aws("s3api", "put-bucket-tagging", "--bucket", bucket, "--tagging", json.dumps({"TagSet": tag_set}))


def destroy(bucket: str) -> None:
    if aws("s3api", "head-bucket", "--bucket", bucket, check=False).returncode != 0:
        print(f"bucket {bucket} is already gone")
        return
    while True:  # delete every object version and delete marker, 1000 at a time
        out = json.loads(aws("s3api", "list-object-versions", "--bucket", bucket, "--max-items", "1000").stdout or "{}")
        objects = [
            {"Key": o["Key"], "VersionId": o["VersionId"]}
            for o in (out.get("Versions") or []) + (out.get("DeleteMarkers") or [])
        ]
        if not objects:
            break
        with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
            json.dump({"Objects": objects, "Quiet": True}, f)
        aws("s3api", "delete-objects", "--bucket", bucket, "--delete", f"file://{f.name}")
    aws("s3api", "delete-bucket", "--bucket", bucket)
    print(f"deleted bucket {bucket}")


if __name__ == "__main__":
    argv = sys.argv[1].split() if len(sys.argv) == 2 else sys.argv[1:]  # Terraform passes one string
    action, name, region_arg, *tag_args = argv
    try:
        create(name, region_arg, tag_args) if action == "create" else destroy(name)
    except subprocess.CalledProcessError as exc:
        sys.exit(f"aws {' '.join(exc.cmd[1:])} failed: {exc.stderr}")
