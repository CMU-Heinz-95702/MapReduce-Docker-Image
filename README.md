# 95-702 Hadoop course image

This repository owns the Docker image used by the Lab 9 / Project 5 student
repository. It packages Hadoop 3.5.0, Python 3 for Hadoop Streaming, and
PySpark 4.3.0 for local Spark exercises.

## Local build

```console
docker build -f docker/Dockerfile -t lab9-hadoop:dev .
tests/smoke_image.sh lab9-hadoop:dev
```

## Try the combined image

From the Lab 9 Compose directory, select the preview image. Put the Part 2 Python
script and its input in the mounted `workspace/` directory.

```console
export HADOOP_IMAGE=ghcr.io/cmu-heinz-95702/mapreduce-docker-image:3.5.0-course.1-pyspark-preview.1
docker compose up -d
docker compose exec hadoop pyspark-python word_counter.py hadoop-lab.txt
```

`pyspark-python` uses Spark’s local filesystem defaults, so the lab output is
available in `workspace/CountData/` on the host. To rerun the example, move the
previous output aside with `docker compose exec hadoop mv CountData CountData-old`.

## Publishing

Pull requests, pushes to `main`, and release tags run the smoke test on
`linux/amd64` and `linux/arm64`. The test checks both a PySpark local WordCount
and a Hadoop Streaming WordCount on YARN in the same container. To publish a
release, create an immutable tag in this form:

```console
git tag image-v3.5.0-course.1
git push origin image-v3.5.0-course.1
```

GitHub Actions publishes `ghcr.io/cmu-heinz-95702/mapreduce-docker-image:3.5.0-course.1`
for both `linux/amd64` and `linux/arm64`. The workflow uses the repository's
built-in `GITHUB_TOKEN`; configure Actions workflow permissions to allow
package writes and make the resulting GHCR package public before students use
it.

Never move or overwrite a released tag. Publish a new `course.N` tag instead.
