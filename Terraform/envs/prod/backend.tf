# Remote state of the prod stack: same bucket as the other stacks, its own key, so each stack has its own state file.
terraform {
  backend "s3" {
    bucket       = "blockbet-tfstate-245928471424"
    key          = "prod/terraform.tfstate"
    region       = "ap-southeast-1"
    profile      = "blockbet"
    use_lockfile = true
    encrypt      = true
  }
}
