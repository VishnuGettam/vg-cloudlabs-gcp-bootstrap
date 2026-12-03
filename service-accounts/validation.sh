PROJECT="alpha-dev-514516"
FOLDER="825808304433"
BUCKET="gs://alpha-dev-514516-tfstate-euw2"

for sa in svc-tf-bootstrap svc-iam-grp-creator svc-iam-acl-grantor; do
  member="serviceAccount:${sa}@${PROJECT}.iam.gserviceaccount.com"
  echo -e "\n===== ${sa} ====="

  echo "-- Project (${PROJECT})"
  gcloud projects get-iam-policy "$PROJECT" \
    --flatten="bindings[].members" \
    --filter="bindings.members=${member}" \
    --format="table(bindings.role)"

  echo "-- Folder (Sandbox-OU)"
  gcloud resource-manager folders get-iam-policy "$FOLDER" \
    --flatten="bindings[].members" \
    --filter="bindings.members=${member}" \
    --format="table(bindings.role)"

  echo "-- State bucket"
  gcloud storage buckets get-iam-policy "$BUCKET" \
    --flatten="bindings[].members" \
    --format="table[no-heading](bindings.role,bindings.condition.title,bindings.members)" \
    | grep "${sa}@" | awk '{print $1, $2}'
done