aws_region = "us-east-1"

# Database configuration
db_name = "djangoapp"
db_username = "djangouser"
db_password = "YourSecurePassword123!"

# S3 bucket (must be globally unique)
s3_bucket_name = "your-unique-bucket-name-2025"

# compute customizations
instance_type = "t3.small"
min_size = 2
max_size = 6
desired_capacity = 2

vpc_cidr = "10.0.0.0/16"
public_subnet_cidrs = ["10.0.1.0/24", "10.0.2.0/24"]
private_subnet_cidrs = ["10.0.10.0/24", "10.0.20.0/24"]

common_tags = {
  Environment = "dev"
  Project     = "xxx"
  Owner       = "xxx"
  ManagedBy   = "xxx"
}
