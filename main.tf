
resource "aws_security_group" "workstation" {
  name        = local.common_tags.Name
  description = "eksctl workstation"

  ingress {
    description = "SSH from my IP"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [local.my_ip]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = local.common_tags
}

resource "aws_instance" "workstation" {
  ami                    = local.ami_id
  instance_type          = "t3.micro"
  vpc_security_group_ids = [aws_security_group.workstation.id]

  # Installs AWS CLI, kubectl and eksctl
  user_data                   = file("${path.module}/workstation.sh")
  user_data_replace_on_change = true

  root_block_device {
    volume_type = "gp3"
    volume_size = 50
    tags        = local.common_tags
  }

  tags = local.common_tags
}

# Deletes the EKS cluster before the workstation is terminated.
resource "terraform_data" "cluster_delete" {
  input = {
    host     = aws_instance.workstation.public_ip
    password = var.ssh_password
    eks_yaml = local.eks_yaml
  }

  provisioner "remote-exec" {
    when = destroy

    inline = [
      "eksctl delete cluster -f ${self.input.eks_yaml} --disable-nodegroup-eviction --wait",
    ]

    connection {
      type     = "ssh"
      user     = "ec2-user"
      password = self.input.password
      host     = self.input.host
    }
  }
}

# Configures AWS credentials and ensures the EKS cluster and node group exist.
resource "terraform_data" "cluster_create" {
  depends_on = [terraform_data.cluster_delete]

  # Re-run when eks.yaml changes or workstation is replaced.
  triggers_replace = [
    aws_instance.workstation.id,
    filemd5("${path.module}/eks.yaml"),
  ]

  connection {
    type     = "ssh"
    user     = "ec2-user"
    password = var.ssh_password
    host     = aws_instance.workstation.public_ip
  }

  provisioner "file" {
    source      = "${path.module}/eks.yaml"
    destination = local.eks_yaml
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",

      "echo 'Waiting for cloud-init to finish...'",
      "sudo cloud-init status --wait > /dev/null",

      "echo 'Configuring AWS credentials...'",
      "aws configure set aws_access_key_id ${local.aws_access_key}",
      "aws configure set aws_secret_access_key ${local.aws_secret_key}",
      "aws configure set region us-east-1",

      "aws sts get-caller-identity",
      "eksctl version && kubectl version --client",

      "echo 'Checking EKS cluster status...'",
      "CLUSTER_STATUS=$(aws eks describe-cluster --name roboshop-dev --region us-east-1 --query 'cluster.status' --output text 2>/dev/null || true)",

      "if [ \"$CLUSTER_STATUS\" = \"ACTIVE\" ]; then",
      "  echo 'EKS cluster already exists.'",

      "  NODEGROUP_STATUS=$(aws eks describe-nodegroup --cluster-name roboshop-dev --nodegroup-name roboshop-dev --region us-east-1 --query 'nodegroup.status' --output text 2>/dev/null || true)",

      "  if [ \"$NODEGROUP_STATUS\" = \"ACTIVE\" ]; then",
      "    echo 'Node group already exists and is ACTIVE. Skipping creation.'",

      "  elif [ -z \"$NODEGROUP_STATUS\" ] || [ \"$NODEGROUP_STATUS\" = \"None\" ]; then",
      "    echo 'Node group does not exist. Creating node group...'",
      "    eksctl create nodegroup --config-file=${local.eks_yaml}",

      "  elif [ \"$NODEGROUP_STATUS\" = \"CREATING\" ]; then",
      "    echo 'Node group is already being created. Waiting...'",
      "    aws eks wait nodegroup-active --cluster-name roboshop-dev --nodegroup-name roboshop-dev --region us-east-1",

      "  else",
      "    echo \"Unexpected node group status: $NODEGROUP_STATUS\"",
      "    exit 1",
      "  fi",

      "elif [ -z \"$CLUSTER_STATUS\" ] || [ \"$CLUSTER_STATUS\" = \"None\" ]; then",
      "  echo 'EKS cluster does not exist. Creating cluster...'",
      "  eksctl create cluster -f ${local.eks_yaml}",

      "else",
      "  echo \"Unexpected EKS cluster status: $CLUSTER_STATUS\"",
      "  exit 1",
      "fi",

      "echo 'Updating kubeconfig...'",
      "aws eks update-kubeconfig --name roboshop-dev --region us-east-1",

      "echo 'Checking Kubernetes worker nodes...'",
      "kubectl get nodes"
    ]
  }
}


# resource "aws_security_group" "workstation" {
#   name        = local.common_tags.Name
#   description = "eksctl workstation"

#   ingress {
#     description = "SSH from my IP"
#     from_port   = 22
#     to_port     = 22
#     protocol    = "tcp"
#     cidr_blocks = [local.my_ip]
#   }

#   egress {
#     from_port   = 0
#     to_port     = 0
#     protocol    = "-1"
#     cidr_blocks = ["0.0.0.0/0"]
#   }

#   tags = local.common_tags
# }

# resource "aws_instance" "workstation" {
#   ami                    = local.ami_id
#   instance_type          = "t3.micro"
#   vpc_security_group_ids = [aws_security_group.workstation.id]

#   # installs aws cli, kubectl, eksctl
#   user_data                   = file("${path.module}/workstation.sh")
#   user_data_replace_on_change = true

#   root_block_device {
#     volume_type = "gp3"
#     volume_size = 50
#     tags        = local.common_tags
#   }

#   tags = local.common_tags
# }

# # Deletes the EKS cluster BEFORE the workstation is terminated.
# # It depends on the instance, so on "terraform destroy" this is destroyed first,
# # while the workstation (with eksctl + credentials) still exists.
# # Kept separate from cluster_create so it still runs even if creation failed.
# resource "terraform_data" "cluster_delete" {
#   input = {
#     host     = aws_instance.workstation.public_ip
#     password = var.ssh_password
#     eks_yaml = local.eks_yaml
#   }

#   provisioner "remote-exec" {
#     when = destroy
#     inline = [
#       # same file used for create; if this fails, destroy stops and the workstation is kept
#       "eksctl delete cluster -f ${self.input.eks_yaml} --disable-nodegroup-eviction --wait",
#     ]

#     connection {
#       type     = "ssh"
#       user     = "ec2-user"
#       password = self.input.password
#       host     = self.input.host
#     }
#   }
# }

# # Configures AWS credentials and creates the EKS cluster from eks.yaml
# resource "terraform_data" "cluster_create" {
#   depends_on = [terraform_data.cluster_delete]

#   # re-run when eks.yaml changes or the workstation is replaced
#   triggers_replace = [
#     aws_instance.workstation.id,
#     filemd5("${path.module}/eks.yaml"),
#   ]

#   connection {
#     type     = "ssh"
#     user     = "ec2-user"
#     password = var.ssh_password
#     host     = aws_instance.workstation.public_ip
#   }

#   provisioner "file" {
#     source      = "${path.module}/eks.yaml"
#     destination = local.eks_yaml
#   }

#   provisioner "remote-exec" {
#     inline = [
#       "set -e",
#       "echo 'waiting for user_data (tool installation) to finish...'",
#       "sudo cloud-init status --wait > /dev/null",
#       "aws configure set aws_access_key_id ${local.aws_access_key}",
#       "aws configure set aws_secret_access_key ${local.aws_secret_key}",
#       "aws configure set region us-east-1",
#       "aws sts get-caller-identity",
#       "eksctl version && kubectl version --client",
#       "eksctl create cluster -f ${local.eks_yaml}",
#       "kubectl get nodes",
#     ]
#   }
# }