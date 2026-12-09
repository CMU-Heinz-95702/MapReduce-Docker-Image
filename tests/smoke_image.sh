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

docker volume create "$volume" >/dev/null
docker run -d --name "$container" \
  -v "$work_dir/datasets:/home/public:ro" \
  -v "$work_dir/checksums.sha256:/opt/course/checksums.sha256:ro" \
  -v "$work_dir/workspace:/home/student/Project5:rw" \
  -v "$volume:/data/hadoop" \
  "$image" >/dev/null

for _ in {1..24}; do
  if docker exec "$container" hadoop-healthcheck; then
    docker exec "$container" test -f \
      /opt/hadoop/share/hadoop/mapreduce/hadoop-mapreduce-examples.jar
    docker exec "$container" python3 --version
    printf 'apple banana apple\ncherry banana\n' |
      docker exec -i "$container" hdfs dfs -put - /user/student/streaming-input.txt
    timeout 180 docker exec "$container" mapred streaming \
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
    exit 0
  fi
  sleep 5
done

echo "Hadoop did not become healthy." >&2
exit 1
