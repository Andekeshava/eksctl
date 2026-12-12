output "workstation_public_ip" {
  value = aws_instance.workstation.public_ip
}

output "ssh_command" {
  value = "ssh ec2-user@${aws_instance.workstation.public_ip}"
}