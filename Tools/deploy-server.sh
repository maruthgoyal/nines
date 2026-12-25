#!/bin/bash
# Puts the server (Backend/) on Google Cloud Run, in whichever project gcloud is set to. This costs money.
#   Tools/deploy-server.sh setup   once: turns on what's needed, asks for each secret, and sets up chores and alerts.
#                                  Safe to run again if it stops halfway. SECRETS_DIR=<folder> reads each secret from a file there instead of asking.
#   Tools/deploy-server.sh         every release: builds, updates the database, then switches over
set -euo pipefail
cd "$(dirname "$0")/../Backend"

region=${REGION:-us-west1}
project=$(gcloud config get-value project 2> /dev/null)
[ -n "$project" ] || { echo "Pick a project first: gcloud config set project <id>"; exit 1; }
runner="nines-server@$project.iam.gserviceaccount.com"
keyless="nines-admin@$project.iam.gserviceaccount.com"
starter="nines-scheduler@$project.iam.gserviceaccount.com"
secrets=(DATABASE_URL MASTER_KEYS ANTHROPIC_API_KEY APPLE_SIGNIN_KEY APPLE_STORE_KEY)

# Turns names into what --set-secrets wants.
from() { local s out=; for s in "$@"; do out+="$s=$s:latest,"; done; echo "${out%,}"; }

has() { "$@" > /dev/null 2>&1; }

deploy() {
  if grep -q 'example\.com\|Your name' cloudrun/env.yaml; then echo "Fill in Backend/cloudrun/env.yaml first."; exit 1; fi
  local version image common full bare
  version=$(git rev-parse --short=12 HEAD)
  image="$region-docker.pkg.dev/$project/nines/server:$version"
  common=(--region "$region" --image "$image" --env-vars-file cloudrun/env.yaml --quiet)
  full=(--service-account "$runner" --set-secrets "$(from "${secrets[@]}")")
  # The admin page and the database update run as someone who can only reach the database, never the keys to what's in it.
  bare=(--service-account "$keyless" --set-secrets "$(from DATABASE_URL)")

  gcloud builds submit --region "$region" --tag "$image" .
  gcloud run jobs deploy nines-migrate "${common[@]}" "${bare[@]}" --args migrate --max-retries 0 --execute-now --wait
  gcloud run jobs deploy nines-chores "${common[@]}" "${full[@]}" --args chores --max-retries 1 --task-timeout 10m
  gcloud run jobs deploy nines-look "${common[@]}" "${full[@]}" --args look --max-retries 0 --task-timeout 15m
  # A coach reply may take 15 minutes. Google has no spending limit, so the most machines is what caps the bill:
  # two can write 160 replies at once. Raise it when more people come. Each also takes a few of the smallest Neon's 105 connections.
  gcloud run deploy nines "${common[@]}" "${full[@]}" --allow-unauthenticated --timeout 960 --cpu 1 --memory 2Gi --concurrency 80 \
    --min-instances 0 --max-instances 2 --cpu-throttling --cpu-boost
  # Google asks who it is before anyone reaches this one.
  gcloud run deploy nines-admin "${common[@]}" "${bare[@]}" --args admin --no-allow-unauthenticated --iap --cpu 1 --memory 512Mi --min-instances 0 --max-instances 1
}

# Starts a job on a schedule.
every() {
  gcloud run jobs add-iam-policy-binding "$1" --region "$region" --member "serviceAccount:$starter" --role roles/run.invoker > /dev/null
  has gcloud scheduler jobs describe "$1" --location "$region" || gcloud scheduler jobs create http "$1" --location "$region" --schedule "$2" --oauth-service-account-email "$starter" \
    --uri "https://run.googleapis.com/v2/projects/$project/locations/$region/jobs/$1:run"
}

setup() {
  gcloud services enable run.googleapis.com cloudbuild.googleapis.com artifactregistry.googleapis.com secretmanager.googleapis.com \
    cloudscheduler.googleapis.com cloudresourcemanager.googleapis.com billingbudgets.googleapis.com iap.googleapis.com monitoring.googleapis.com
  has gcloud artifacts repositories describe nines --location "$region" || gcloud artifacts repositories create nines --repository-format docker --location "$region"
  has gcloud iam service-accounts describe "$runner" || gcloud iam service-accounts create nines-server
  has gcloud iam service-accounts describe "$keyless" || gcloud iam service-accounts create nines-admin
  has gcloud iam service-accounts describe "$starter" || gcloud iam service-accounts create nines-scheduler
  for s in "${secrets[@]}"; do
    has gcloud secrets describe "$s" || gcloud secrets create "$s" --replication-policy automatic
    if ! has gcloud secrets versions describe latest --secret "$s"; then
      if [ -n "${SECRETS_DIR:-}" ]; then
        gcloud secrets versions add "$s" --data-file "$SECRETS_DIR/$s"
      else
        echo "Paste $s, then press Return and Control-D:"
        gcloud secrets versions add "$s" --data-file -
      fi
    fi
    gcloud secrets add-iam-policy-binding "$s" --member "serviceAccount:$runner" --role roles/secretmanager.secretAccessor > /dev/null
  done
  gcloud secrets add-iam-policy-binding DATABASE_URL --member "serviceAccount:$keyless" --role roles/secretmanager.secretAccessor > /dev/null
  deploy
  # Four times a day. Plans are looked at again six hours before they lapse, so none is missed.
  every nines-chores "17 */6 * * *"
  # Three times an hour, for the coach to text first.
  every nines-look "*/20 * * * *"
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
  gcloud monitoring policies list --format 'value(displayName)' | grep -qx "Nines logged an error" || gcloud monitoring policies create --policy-from-file cloudrun/alert.yaml
  # Sends that alert to whoever runs this.
  local policy channel
  policy=$(gcloud monitoring policies list --filter 'displayName="Nines logged an error"' --format 'value(name)')
  channel=$(gcloud beta monitoring channels list --filter 'displayName="Nines"' --format 'value(name)')
  [ -n "$channel" ] || channel=$(gcloud beta monitoring channels create --display-name Nines --type email --channel-labels "email_address=$me" --format 'value(name)')
  gcloud monitoring policies update "$policy" --add-notification-channels "$channel"
  echo "Without a Google Workspace, the admin page needs its sign-in client made once by hand. First give it a name, External:"
  echo "https://console.cloud.google.com/auth/branding?project=$project"
  echo "Then in nines-admin's settings here (three dots at the far right of its row),"
  echo "pick Custom OAuth, then Auto Generate Credentials, and save: https://console.cloud.google.com/security/iap?project=$project"
}

case "${1:-deploy}" in deploy | setup) "${1:-deploy}" ;; *) sed -n '2,6p' "../Tools/$(basename "$0")"; exit 1 ;; esac
