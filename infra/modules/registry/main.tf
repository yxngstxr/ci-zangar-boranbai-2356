# Private container registry for the app image: immutable tags (git SHA), scan on push.

resource "aws_ecr_repository" "app" {
  name                 = "${var.prefix}/app"
  image_tag_mutability = "IMMUTABLE"
  force_delete         = true # lab: lets terraform destroy remove the images too

  image_scanning_configuration {
    scan_on_push = true
  }

  encryption_configuration {
    encryption_type = "AES256"
  }
}

# Keep the last 20 images (enough for rollbacks), delete older ones.
resource "aws_ecr_lifecycle_policy" "app" {
  repository = aws_ecr_repository.app.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "keep last 20 images"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = 20
      }
      action = { type = "expire" }
    }]
  })
}

variable "prefix" {
  type = string
}

output "repository_url" {
  value = aws_ecr_repository.app.repository_url
}

output "repository_name" {
  value = aws_ecr_repository.app.name
}
