# AWS Portfolio Website — Private S3 + CloudFront + Terraform + OIDC CI/CD

My portfolio site, hosted on AWS the secure way and built entirely as code.

**Live:** https://d3mevwqjx5s0u8.cloudfront.net

## Architecture

```mermaid
flowchart LR
    Visitor -->|HTTPS| CF[CloudFront<br/>HTTPS redirect · caching · security headers]
    CF -->|Origin Access Control<br/>signed requests only| S3[(Private S3 bucket<br/>eu-central-1 · versioning on)]
    CF -->|access logs| LOGS[(Private log bucket<br/>auto-delete after 30 days)]
    GH[GitHub Actions] -->|OIDC · short-lived credentials| S3
    GH -->|cache invalidation| CF
```

My S3 bucket is **private** — there is no public access to it at all. CloudFront is the only door, and my bucket policy allows reads only from this one distribution. Trying the direct S3 link returns `403 AccessDenied`, which proves the design works.

## Key security decisions

- **Private bucket + CloudFront (OAC)** instead of public S3 website hosting: no direct access to my files, HTTPS enforced, caching at the edge.
- **CI/CD without stored keys:** I deploy with GitHub Actions using OIDC. GitHub proves its identity to AWS and gets short-lived credentials for each deploy — I never store permanent AWS keys in GitHub. My deploy role can only write to this one bucket and invalidate this one distribution.
- **Security headers:** I attach a response headers policy at CloudFront — HSTS, `nosniff`, frame denial, a strict content security policy (no scripts), and a referrer policy — so every response carries them without changing my site files.
- **Access logs with privacy in mind:** I log CloudFront visits to a separate private bucket and auto-delete logs after 30 days, because they contain visitor IP addresses.
- **No EC2:** my site is static HTML, so a server would only add cost, patching, and attack surface. I use the simplest service that fits.
- **Everything as code:** my bucket, distribution, OIDC role, logging, and headers are all Terraform — I can rebuild or destroy the whole setup with one command.
- **Account safety first:** I set up MFA on root and my IAM user, no root access keys, and a monthly budget alarm before deploying anything.

## Deploy

I push to `main`, and GitHub Actions deploys automatically when `site/` changes.

For infrastructure changes:

```bash
cd terraform
terraform init
terraform plan    # I review before applying, always
terraform apply
```

## Teardown

```bash
aws s3 rm s3://<bucket-name> --recursive   # I empty the buckets first (versioning is on)
cd terraform
terraform destroy
```

## Cost

Near zero: a static site on S3 + CloudFront costs cents per month, and my budget alarm guards against surprises.

## What I learned

- Why root should have MFA and no access keys, and daily work belongs to an IAM user with limited permissions.
- How CloudFront + Origin Access Control keeps an S3 bucket private while still serving a public website.
- How OIDC removes stored cloud keys from CI/CD.
- The Terraform workflow: I write code, `plan` to review exactly what will change, then `apply` — and I commit the lock file so my provider version is pinned.
- How to respond when sensitive files reach a public repo: make it private first, remove and gitignore the folder, purge it from history with git-filter-repo, then force-push the clean history.