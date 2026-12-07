# Remote state: stored in the bucket created by Terraform/bootstrap. A backend block cannot use variables,
# so the values are written out (copied from the bootstrap output `backend_snippet`).
terraform {
  backend "s3" {
    bucket       = "blockbet-tfstate-245928471424"
    key          = "prod/terraform.tfstate"
    region       = "ap-southeast-1"
    profile      = "blockbet"
    use_lockfile = true # lock file next to the state (needs Terraform >= 1.10), no DynamoDB table
    encrypt      = true
  }
}
