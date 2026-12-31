#!/bin/bash
set -euo pipefail
if ! git rev-parse --verify HEAD^ >/dev/null 2>&1; then
  echo "이전 커밋이 없어 버전 비교를 생략합니다."
  exit 0
fi
if [ -z "$(git diff --name-only HEAD^ HEAD -- ios/)" ]; then exit 0; fi
old=$(git show HEAD^:ios/project.yml | sed -n "s/.*MARKETING_VERSION: '\\([0-9.]*\\)'.*/\\1/p" | head -n 1)
new=$(sed -n "s/.*MARKETING_VERSION: '\\([0-9.]*\\)'.*/\\1/p" ios/project.yml | head -n 1)
# User-requested 1.6.99 preview transition, with an increased build number.
if [ "$old" = "1.7.0" ] && [ "$new" = "1.6.99" ]; then
  old_build=$(git show HEAD^:ios/project.yml | sed -n "s/.*CURRENT_PROJECT_VERSION: '\\([0-9]*\\)'.*/\\1/p" | head -n 1)
  new_build=$(sed -n "s/.*CURRENT_PROJECT_VERSION: '\\([0-9]*\\)'.*/\\1/p" ios/project.yml | head -n 1)
  if [ -n "$old_build" ] && [ -n "$new_build" ] && [ "$new_build" -gt "$old_build" ]; then exit 0; fi
fi
awk -v old="$old" -v new="$new" 'BEGIN {
  if (old !~ /^[0-9]+\.[0-9]+\.[0-9]+$/ || new !~ /^[0-9]+\.[0-9]+\.[0-9]+$/) exit 1
  split(old,a,"."); split(new,b,".")
  for (i=1;i<=3;i++) { if (b[i]+0>a[i]+0) exit 0; if (b[i]+0<a[i]+0) exit 1 }
  exit 1
}' || { echo "iOS 변경 시 MARKETING_VERSION을 올려 주세요 ($old -> $new)."; exit 1; }
