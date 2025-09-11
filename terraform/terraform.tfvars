aws_region = "eu-north-1" 
s3_bucket_name = "django-app-azeemah-20241207-bucket" 
 
db_name = "djangoapp"
db_username = "djangouser"
db_password = "myrealpassword"  

instance_type = "t3.small" 
min_size = 2
max_size = 3
desired_capacity = 2

vpc_cidr = "10.0.0.0/16"
public_subnet_cidrs = ["10.0.1.0/24", "10.0.2.0/24"]
private_subnet_cidrs = ["10.0.10.0/24", "10.0.20.0/24"]

common_tags = {
  Environment = "dev"
  Project     = "django-app"
  Owner       = "azeemah"
  ManagedBy   = "terraform"
}
