# Same bucket as envs/prod, different key: each stack has its own state file, so destroying prod never touches this one.
terraform {
  backend "s3" {
    bucket       = "blockbet-tfstate-245928471424"
    key          = "persistent/terraform.tfstate"
    region       = "ap-southeast-1"
    profile      = "blockbet"
    use_lockfile = true
    encrypt      = true
  }
}
