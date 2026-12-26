#!/bin/bash
# Puts the server (Backend/) on Google Cloud Run, in whichever project gcloud is set to. This costs money.
#   Tools/deploy-server.sh setup   once: turns on what's needed, asks for each secret, and sets up chores, new passwords and alerts.
#                                  Safe to run again if it stops halfway. SECRETS_DIR=<folder> reads each secret from a file there instead of asking.
#   Tools/deploy-server.sh         every release: builds, updates the database, tries the new version before anyone gets it,
#                                  switches over, and switches back by itself if it then goes wrong
#   Tools/deploy-server.sh back    goes back to the version before
#   Tools/deploy-server.sh watch   sets up the outside check and the alerts again after they change
set -euo pipefail
cd "$(dirname "$0")/../Backend"

region=${REGION:-us-west1}
project=$(gcloud config get-value project 2> /dev/null)
[ -n "$project" ] || { echo "Pick a project first: gcloud config set project <id>"; exit 1; }
runner="nines-server@$project.iam.gserviceaccount.com"
keyless="nines-admin@$project.iam.gserviceaccount.com"
keeper="nines-keeper@$project.iam.gserviceaccount.com"
starter="nines-scheduler@$project.iam.gserviceaccount.com"
secrets=(MASTER_KEYS ANTHROPIC_API_KEY APPLE_SIGNIN_KEY APPLE_STORE_KEY)
# The owner's address of the database, and those of the two services, which `nines rotate` fills in.
addresses=(DATABASE_URL SERVER_DATABASE_URL ADMIN_DATABASE_URL)

# Turns names into what --set-secrets wants.
from() { local s out=; for s in "$@"; do out+="$s=$s:latest,"; done; echo "${out%,}"; }

has() { "$@" > /dev/null 2>&1; }

# What the server's page at Google says: the version people get, or the address of the one being tried.
now() {
  gcloud run services describe nines --region "$region" --format json 2> /dev/null | python3 -c '
import json, sys
for t in json.load(sys.stdin)["status"]["traffic"]:
    if sys.argv[1] == "serving" and t.get("percent"): print(t["revisionName"])
    if sys.argv[1] in ("next", "before") and t.get("tag") == sys.argv[1]: print(t["url"] if sys.argv[1] == "next" else t["revisionName"])' "$1"
}

# Whether the server at an address works: it's up, its database answers, its pages show, and it turns away strangers.
works() {
  local path want got
  while read -r path want; do
    got=$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 --retry 3 --retry-delay 2 "$1$path" || true)
    [ "$got" = "$want" ] || { echo "$path said $got, not $want."; return 1; }
  done <<< "/health 204
/readyz 204
/privacy 200
/v1/account 401"
}

switch() { gcloud run services update-traffic nines --region "$region" --to-revisions "$1=100" --quiet; }

back() {
  local old; old=$(now before)
  [ -n "$old" ] || { echo "There's no version before this one."; exit 1; }
  switch "$old"
}

deploy() {
  if grep -q 'example\.com\|Your name' cloudrun/env.yaml; then echo "Fill in Backend/cloudrun/env.yaml first."; exit 1; fi
  local version image common full bare owner
  version=$(git rev-parse --short=12 HEAD)
  image="$region-docker.pkg.dev/$project/nines/server:$version"
  common=(--region "$region" --image "$image" --env-vars-file cloudrun/env.yaml --quiet)
  # Everyone gets their own login to the database, which can do no more than they need. It's a file, because Google reads
  # that again each time, so a new password arrives without a new version.
  full=(--service-account "$runner" --set-secrets "$(from "${secrets[@]}"),/database/url=SERVER_DATABASE_URL:latest")
  # The coach's voice is optional: without its key, phones use their own.
  ! has gcloud secrets versions describe latest --secret ELEVENLABS_API_KEY || full[3]+=",ELEVENLABS_API_KEY=ELEVENLABS_API_KEY:latest"
  # The admin page can't reach the keys to what's in the database.
  bare=(--service-account "$keyless" --set-secrets "/database/url=ADMIN_DATABASE_URL:latest")
  # Only these two jobs are the owner.
  owner=(--service-account "$keeper" --set-secrets "$(from DATABASE_URL)")

  gcloud builds submit --region "$region" --tag "$image" .
  gcloud run jobs deploy nines-migrate "${common[@]}" "${owner[@]}" --args migrate --max-retries 0 --execute-now --wait
  gcloud run jobs deploy nines-rotate "${common[@]}" "${owner[@]}" --args rotate --max-retries 0 --task-timeout 10m
  # The first time, the services have no logins yet.
  { has gcloud secrets versions describe latest --secret SERVER_DATABASE_URL && has gcloud secrets versions describe latest --secret ADMIN_DATABASE_URL; } ||
    gcloud run jobs execute nines-rotate --region "$region" --wait
  # A coach reply may take 15 minutes. Google has no spending limit, so the most machines is what caps the bill:
  # two can write 160 replies at once. Raise it when more people come. Each also takes a few of the smallest Neon's 105 connections.
  # The probes don't ask the database: starting again wouldn't fix that.
  local old new quiet=(); old=$(now serving || true)
  [ -z "$old" ] || quiet=(--no-traffic --tag next)
  gcloud run deploy nines "${common[@]}" "${full[@]}" ${quiet[@]+"${quiet[@]}"} --allow-unauthenticated --timeout 960 --cpu 1 --memory 2Gi --concurrency 80 \
    --min-instances 0 --max-instances 2 --cpu-throttling --cpu-boost \
    --startup-probe httpGet.path=/health,periodSeconds=2,timeoutSeconds=2,failureThreshold=30 \
    --liveness-probe httpGet.path=/health,periodSeconds=30,timeoutSeconds=5,failureThreshold=4
  if [ -n "$old" ]; then
    works "$(now next)" || { echo "The new version doesn't work, so everyone stays on $old."; exit 1; }
    new=$(gcloud run services describe nines --region "$region" --format 'value(status.latestCreatedRevisionName)')
    gcloud run services update-traffic nines --region "$region" --update-tags "before=$old" --quiet
    switch "$new"
    settle "$new" || { switch "$old"; echo "The new version went wrong, so everyone is back on $old."; exit 1; }
  fi
  gcloud run jobs deploy nines-chores "${common[@]}" "${full[@]}" --args chores --max-retries 1 --task-timeout 10m
  gcloud run jobs deploy nines-look "${common[@]}" "${full[@]}" --args look --max-retries 0 --task-timeout 15m
  # Google asks who it is before anyone reaches this one.
  gcloud run deploy nines-admin "${common[@]}" "${bare[@]}" --args admin --no-allow-unauthenticated --iap --cpu 1 --memory 512Mi --min-instances 0 --max-instances 1
}

# Three minutes with everyone on the new version. After that, the alerts keep watch.
settle() {
  local url bad; url=$(sed -nE 's/^PUBLIC_URL: *"?([^" ]+).*/\1/p' cloudrun/env.yaml)
  echo "Watching the new version for three minutes."
  for _ in 1 2 3 4 5 6; do
    sleep 30
    works "$url" || return 1
    bad=$(gcloud logging read "resource.type=cloud_run_revision AND resource.labels.revision_name=$1 AND severity>=ERROR" --freshness 10m --limit 3 --format 'value(jsonPayload.msg,jsonPayload.error,textPayload)') || return 1
    [ -z "$bad" ] || { echo "It logged: $bad"; return 1; }
  done
}

# Google asks the server from outside every five minutes, and emails whoever runs this when it's down or logs an error.
watch() {
  local me host policy channel name file
  me=$(gcloud config get-value account 2> /dev/null)
  host=$(sed -nE 's#^PUBLIC_URL: *"?https://([^"/ ]+).*#\1#p' cloudrun/env.yaml)
  # /health leaves the database asleep. If that's what is down, requests log errors.
  gcloud monitoring uptime list-configs --format 'value(displayName)' | grep -qx Nines || gcloud monitoring uptime create Nines \
    --resource-type uptime-url --resource-labels "host=$host,project_id=$project" --protocol https --path /health --period 5 --timeout 30 --status-codes 204
  channel=$(gcloud beta monitoring channels list --filter 'displayName="Nines"' --format 'value(name)')
  [ -n "$channel" ] || channel=$(gcloud beta monitoring channels create --display-name Nines --type email --channel-labels "email_address=$me" --format 'value(name)')
  for file in cloudrun/alert.yaml cloudrun/down.yaml; do
    name=$(sed -n 's/^displayName: //p' "$file")
    policy=$(gcloud monitoring policies list --filter "displayName=\"$name\"" --format 'value(name)')
    if [ -n "$policy" ]; then gcloud monitoring policies update "$policy" --policy-from-file "$file"
    else policy=$(gcloud monitoring policies create --policy-from-file "$file" --format 'value(name)'); fi
    gcloud monitoring policies update "$policy" --add-notification-channels "$channel"
  done
}

# Starts a job on a schedule. Google sometimes can't start one, and tries again: twice at once does no harm, since each run takes only what's still due.
every() {
  gcloud run jobs add-iam-policy-binding "$1" --region "$region" --member "serviceAccount:$starter" --role roles/run.invoker > /dev/null
  local do=create
  if has gcloud scheduler jobs describe "$1" --location "$region"; then do=update; fi
  gcloud scheduler jobs "$do" http "$1" --location "$region" --schedule "$2" --oauth-service-account-email "$starter" --max-retry-attempts 3 --min-backoff 30s \
    --uri "https://run.googleapis.com/v2/projects/$project/locations/$region/jobs/$1:run"
}

setup() {
  gcloud services enable run.googleapis.com cloudbuild.googleapis.com artifactregistry.googleapis.com secretmanager.googleapis.com \
    cloudscheduler.googleapis.com cloudresourcemanager.googleapis.com billingbudgets.googleapis.com iap.googleapis.com monitoring.googleapis.com
  has gcloud artifacts repositories describe nines --location "$region" || gcloud artifacts repositories create nines --repository-format docker --location "$region"
  has gcloud iam service-accounts describe "$runner" || gcloud iam service-accounts create nines-server
  has gcloud iam service-accounts describe "$keyless" || gcloud iam service-accounts create nines-admin
  has gcloud iam service-accounts describe "$starter" || gcloud iam service-accounts create nines-scheduler
  has gcloud iam service-accounts describe "$keeper" || gcloud iam service-accounts create nines-keeper
  for s in "${addresses[@]}"; do
    has gcloud secrets describe "$s" || gcloud secrets create "$s" --replication-policy automatic
    for role in secretAccessor secretVersionManager; do
      gcloud secrets add-iam-policy-binding "$s" --member "serviceAccount:$keeper" --role "roles/secretmanager.$role" > /dev/null
    done
  done
  gcloud secrets add-iam-policy-binding SERVER_DATABASE_URL --member "serviceAccount:$runner" --role roles/secretmanager.secretAccessor > /dev/null
  gcloud secrets add-iam-policy-binding ADMIN_DATABASE_URL --member "serviceAccount:$keyless" --role roles/secretmanager.secretAccessor > /dev/null
  for s in DATABASE_URL "${secrets[@]}"; do
    has gcloud secrets describe "$s" || gcloud secrets create "$s" --replication-policy automatic
    if ! has gcloud secrets versions describe latest --secret "$s"; then
      if [ -n "${SECRETS_DIR:-}" ]; then
        gcloud secrets versions add "$s" --data-file "$SECRETS_DIR/$s"
      else
        echo "Paste $s, then press Return and Control-D:"
        gcloud secrets versions add "$s" --data-file -
      fi
    fi
    [ "$s" = DATABASE_URL ] || gcloud secrets add-iam-policy-binding "$s" --member "serviceAccount:$runner" --role roles/secretmanager.secretAccessor > /dev/null
  done
  # Paste a key at Google later, then deploy.
  has gcloud secrets describe ELEVENLABS_API_KEY || gcloud secrets create ELEVENLABS_API_KEY --replication-policy automatic
  gcloud secrets add-iam-policy-binding ELEVENLABS_API_KEY --member "serviceAccount:$runner" --role roles/secretmanager.secretAccessor > /dev/null
  deploy
  # Four times a day. Plans are looked at again six hours before they lapse, so none is missed.
  every nines-chores "17 */6 * * *"
  # Twice an hour, for the coach to text first. Each run keeps Neon awake for five minutes, about 32 compute hours a month in all.
  every nines-look "*/30 * * * *"
  # New passwords for the database, every Monday. Nobody has to start again for them.
  every nines-rotate "40 11 * * 1"
  local me number billing
  me=$(gcloud config get-value account 2> /dev/null)
  number=$(gcloud projects describe "$project" --format 'value(projectNumber)')
  gcloud beta services identity create --service iap.googleapis.com
  gcloud run services add-iam-policy-binding nines-admin --region "$region" --member "serviceAccount:service-$number@gcp-sa-iap.iam.gserviceaccount.com" --role roles/run.invoker
  gcloud iap web add-iam-policy-binding --region "$region" --resource-type cloud-run --service nines-admin --member "user:$me" --role roles/iap.httpsResourceAccessor
  # Emails whoever owns the billing account. It doesn't stop anything.
  billing=$(gcloud billing projects describe "$project" --format 'value(billingAccountName.basename())')
  gcloud billing budgets list --billing-account "$billing" --format 'value(displayName)' | grep -qx Nines || gcloud billing budgets create --billing-account "$billing" \
    --display-name "Nines" --budget-amount 25 --filter-projects "projects/$project" \
    --threshold-rule percent=0.5 --threshold-rule percent=0.9 --threshold-rule percent=1.0
  watch
  echo "Without a Google Workspace, the admin page needs its sign-in client made once by hand. First give it a name, External:"
  echo "https://console.cloud.google.com/auth/branding?project=$project"
  echo "Then in nines-admin's settings here (three dots at the far right of its row),"
  echo "pick Custom OAuth, then Auto Generate Credentials, and save: https://console.cloud.google.com/security/iap?project=$project"
}

case "${1:-deploy}" in deploy | setup | back | watch) "${1:-deploy}" ;; *) sed -n '2,9p' "../Tools/$(basename "$0")"; exit 1 ;; esac
