#!/usr/bin/env bash
set -Eeuo pipefail

readonly image="${1:?usage: smoke_image.sh IMAGE}"
work_dir="$(mktemp -d)"
readonly container="lab9-hadoop-smoke-${work_dir##*.}"
readonly volume="${container}-data"

cleanup() {
  if (( $? != 0 )); then
    docker logs "$container" >&2 || true
  fi
  docker exec "$container" rm -rf -- /home/student/Project5/CountData >/dev/null 2>&1 || true
  docker rm -f "$container" >/dev/null 2>&1 || true
  docker volume rm "$volume" >/dev/null 2>&1 || true
  rm -rf "$work_dir"
}
trap cleanup EXIT

mkdir -p "$work_dir/datasets" "$work_dir/workspace"
chmod 0777 "$work_dir/workspace"
touch \
  "$work_dir/datasets/words.txt" \
  "$work_dir/datasets/combinedYears.txt" \
  "$work_dir/datasets/P1V.txt" \
  "$work_dir/datasets/CrimeLatLonXYTabs.txt" \
  "$work_dir/checksums.sha256"

cat > "$work_dir/workspace/mapper.py" <<'PY'
import sys

for line in sys.stdin:
    for word in line.split():
        print(f"{word}\t1")
PY

cat > "$work_dir/workspace/reducer.py" <<'PY'
import sys
from itertools import groupby

records = (line.rstrip("\n").split("\t", 1) for line in sys.stdin)
for word, group in groupby(records, key=lambda record: record[0]):
    count = sum(int(value) for _, value in group)
    print(f"{word}\t{count}")
PY

cat > "$work_dir/workspace/word_counter.py" <<'PY'
from operator import add

from pyspark import SparkConf, SparkContext

conf = SparkConf().setMaster("local").setAppName("Course Image WordCount")
with SparkContext(conf=conf) as spark:
    words = spark.textFile("wordcount-input.txt").flatMap(lambda line: line.split(" "))
    words.map(lambda word: (word, 1)).reduceByKey(add).saveAsTextFile("CountData")
PY

printf 'apple banana apple\ncherry banana\n' > "$work_dir/workspace/wordcount-input.txt"

docker volume create "$volume" >/dev/null
docker run -d --name "$container" --init --memory 4g \
  -v "$work_dir/datasets:/home/public:ro" \
  -v "$work_dir/checksums.sha256:/opt/course/checksums.sha256:ro" \
  -v "$work_dir/workspace:/home/student/Project5:rw" \
  -v "$volume:/data/hadoop" \
  "$image" >/dev/null

for _ in {1..24}; do
  if docker exec "$container" timeout 30 hadoop-healthcheck; then
    docker exec "$container" test -f \
      /opt/hadoop/share/hadoop/mapreduce/hadoop-mapreduce-examples.jar
    docker exec "$container" python3 --version
    docker exec "$container" timeout 180 pyspark-python word_counter.py
    LC_ALL=C sort "$work_dir"/workspace/CountData/part-* > "$work_dir/spark-actual"
    printf "('apple', 2)\n('banana', 2)\n('cherry', 1)\n" > "$work_dir/spark-expected"
    diff -u "$work_dir/spark-expected" "$work_dir/spark-actual"

    docker exec "$container" hdfs dfs -put wordcount-input.txt /user/student/streaming-input.txt
    docker exec "$container" timeout 240 mapred streaming \
      -D mapreduce.job.reduces=1 \
      -files file:///home/student/Project5/mapper.py,file:///home/student/Project5/reducer.py \
      -mapper 'python3 mapper.py' \
      -reducer 'python3 reducer.py' \
      -input /user/student/streaming-input.txt \
      -output /user/student/streaming-output
    docker exec "$container" hdfs dfs -cat '/user/student/streaming-output/part-*' \
      > "$work_dir/actual"
    printf 'apple\t2\nbanana\t2\ncherry\t1\n' > "$work_dir/expected"
    diff -u "$work_dir/expected" "$work_dir/actual"

    # verify-datasets must pass with matching hashes and fail on a mismatch.
    # Write in place so the single-file bind mount sees the new contents.
    empty_sha=e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855
    for name in words.txt combinedYears.txt P1V.txt CrimeLatLonXYTabs.txt; do
      printf '%s  %s\n' "$empty_sha" "$name"
    done > "$work_dir/checksums.sha256"
    docker exec "$container" verify-datasets
    printf '%064d  words.txt\n' 0 > "$work_dir/checksums.sha256"
    if docker exec "$container" verify-datasets; then
      echo "verify-datasets accepted a checksum mismatch." >&2
      exit 1
    fi

    mkdir -p "$work_dir/workspace/Part_1/src"
    printf 'public class Task0 {}\n' > "$work_dir/workspace/Part_1/src/Task0.java"
    printf 'apple\t2\n' > "$work_dir/workspace/Part_1/Task0Output"
    docker exec "$container" lab-submit
    docker exec "$container" /opt/pyspark/bin/python -c '
import json, zipfile
with zipfile.ZipFile("submission.zip") as z:
    names = set(z.namelist())
    assert {"Part_1/src/Task0.java", "Part_1/Task0Output", "manifest.json"} <= names, names
    assert json.loads(z.read("manifest.json"))["contract_version"] == "1"
'
    exit 0
  fi
  sleep 5
done

echo "Hadoop did not become healthy." >&2
exit 1
