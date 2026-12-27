# SafePulse Firebase deployment

## Teammate access

The `team` Firebase alias points to `safe-pulse-e5637`. The project owner grants each teammate's Google account the access needed for their role in [Firebase project permissions](https://console.firebase.google.com/project/safe-pulse-e5637/settings/iam). Each teammate runs `firebase login` and `firebase use team` from the repository root. For individual CLI commands, use `--project team`. Local emulators continue to target `demo-safepulse`.

## One-time cloud setup

A Google Cloud administrator for `safe-pulse-e5637` runs the commands below in [Google Cloud Shell](https://shell.cloud.google.com/). Set up the Blaze plan, a default Firestore database and a default Storage bucket in the Firebase console first. In Storage Rules, enable the connection to Firestore for the existing cross-service doctor verification rule. Set the `ROUTES_API_KEY` secret with `firebase functions:secrets:set ROUTES_API_KEY --project safe-pulse-e5637`. Keep the value in Secret Manager.

Create a dedicated deployer identity and trust only the Safe-Pulse repository's manual deployment workflow on `develop`. The pool and provider names below are reserved for this workflow.

```bash
PROJECT=safe-pulse-e5637
PROJECT_NUMBER="$(gcloud projects describe "$PROJECT" --format='value(projectNumber)')"
DEPLOYER="github-firebase-deploy@$PROJECT.iam.gserviceaccount.com"

gcloud services enable --project "$PROJECT" \
  iam.googleapis.com iamcredentials.googleapis.com sts.googleapis.com \
  firebase.googleapis.com firebaserules.googleapis.com firestore.googleapis.com \
  firebasestorage.googleapis.com storage.googleapis.com cloudfunctions.googleapis.com \
  cloudbuild.googleapis.com artifactregistry.googleapis.com run.googleapis.com \
  eventarc.googleapis.com pubsub.googleapis.com cloudscheduler.googleapis.com \
  cloudtasks.googleapis.com secretmanager.googleapis.com

gcloud iam service-accounts create github-firebase-deploy --project "$PROJECT"

gcloud iam workload-identity-pools create safepulse-github \
  --project "$PROJECT" --location global --display-name 'SafePulse GitHub Actions'

gcloud iam workload-identity-pools providers create-oidc github \
  --project "$PROJECT" --location global --workload-identity-pool safepulse-github \
  --issuer-uri https://token.actions.githubusercontent.com \
  --attribute-mapping 'google.subject=assertion.sub,attribute.repository_id=assertion.repository_id' \
  --attribute-condition "assertion.repository_id == '1513575779' && assertion.repository_owner_id == '345972272' && assertion.ref == 'refs/heads/develop' && assertion.event_name == 'workflow_dispatch' && assertion.workflow_ref.endsWith('/.github/workflows/deploy-firebase.yml@refs/heads/develop')"

gcloud iam service-accounts add-iam-policy-binding "$DEPLOYER" \
  --project "$PROJECT" --role roles/iam.workloadIdentityUser \
  --member "principalSet://iam.googleapis.com/projects/$PROJECT_NUMBER/locations/global/workloadIdentityPools/safepulse-github/attribute.repository_id/1513575779"

for role in firebase.viewer serviceusage.serviceUsageConsumer cloudfunctions.admin \
  firebaserules.admin datastore.indexAdmin cloudscheduler.admin cloudtasks.admin \
  artifactregistry.admin secretmanager.viewer firebasestorage.viewer; do
  gcloud projects add-iam-policy-binding "$PROJECT" \
    --member "serviceAccount:$DEPLOYER" --role "roles/$role"
done

gcloud iam service-accounts add-iam-policy-binding \
  "$PROJECT_NUMBER-compute@developer.gserviceaccount.com" --project "$PROJECT" \
  --member "serviceAccount:$DEPLOYER" --role roles/iam.serviceAccountUser

printf 'FIREBASE_WIF_PROVIDER=projects/%s/locations/global/workloadIdentityPools/safepulse-github/providers/github\n' "$PROJECT_NUMBER"
```

If the project uses a custom runtime or build service account, grant the deployer `roles/iam.serviceAccountUser` on the accounts actually used. Give the runtime identity Firestore access and Cloud Tasks enqueue permission for escalation, and enable invocation of the private task handler by the queue's caller. Review the project's service agents and build account permissions before the first deployment. If the CLI requests new permissions to modify a secret's IAM policy, grant the runtime identity access to that individual secret as project administrator.

Under [GitHub Actions variables](https://github.com/rahul07karthick-art/Safe-Pulse/settings/variables/actions), add a repository variable named `FIREBASE_WIF_PROVIDER` with the value printed above. The workflow exchanges GitHub's identity token for short-lived Google credentials.

## Deploy from GitHub

After merging the workflow into `develop`, open [GitHub Actions](https://github.com/rahul07karthick-art/Safe-Pulse/actions), choose **Deploy SafePulse backend**, and run it on `develop`. The workflow builds and checks the backend, then deploys Functions and the Firestore and Storage configuration in the repository. A successful deploy replaces the deployed security rules with the version in Git.

References: [Firebase CLI](https://firebase.google.com/docs/cli), [Google Cloud federation setup](https://cloud.google.com/iam/docs/workload-identity-federation-with-deployment-pipelines), and [Cloud Functions IAM](https://cloud.google.com/functions/docs/reference/iam/roles).
