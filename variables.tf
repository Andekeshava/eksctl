variable "project" {
  default = "roboshop"
}

variable "environment" {
  default = "dev"
}

# profile from your local ~/.aws/credentials whose keys are copied to the workstation
variable "aws_profile" {
  type    = string
  default = "default"
}

# ec2-user password of the joindevops AMI, used for SSH from terraform
variable "ssh_password" {
  type      = string
  default = "DevOps321"
}