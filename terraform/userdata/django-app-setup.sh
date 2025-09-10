#!/bin/bash

set -e  # Exit immediately if a command fails
set -u  # Treat unset variables as errors

# Log all output for debugging
exec > >(tee /var/log/user-data.log) 2>&1

echo "Starting Django deployment at $(date)"

# Update system
sudo apt update -y
sudo apt upgrade -y

# Install required packages
sudo apt install -y python3 python3-pip git nginx curl unzip python3-venv python3-full

# Install Python dependencies globally
pip3 install gunicorn psycopg2-binary boto3 --break-system-packages

# Clone the application to ubuntu user home
cd /home/ubuntu
if [ ! -d "Technical_DevOps_app" ]; then
    echo "Cloning repository..."
    git clone https://github.com/cognetiks/Technical_DevOps_app.git
else
    echo "Repository already exists, pulling latest changes..."
    cd Technical_DevOps_app
    git pull origin main || git pull origin master || echo "Could not pull latest changes"
    cd /home/ubuntu
fi

cd Technical_DevOps_app
python3 -m venv venv
source venv/bin/activate
pip3 install -r requirements.txt

# Create environment file for the service
sudo tee /etc/systemd/system/django.env > /dev/null << EOF
RDS_DB_NAME=${db_name}
RDS_USERNAME=${db_username}
RDS_PASSWORD=${db_password}
RDS_HOSTNAME=${rds_endpoint}
RDS_PORT=5432
S3_BUCKET_NAME=${s3_bucket_name}
EOF

# Run migrations and collectstatic
cd /home/ubuntu/Technical_DevOps_app
source venv/bin/activate
export RDS_DB_NAME=${db_name}
export RDS_USERNAME=${db_username}
export RDS_PASSWORD=${db_password}
export RDS_HOSTNAME=${rds_endpoint}
export RDS_PORT=5432
export S3_BUCKET_NAME=${s3_bucket_name}

python manage.py migrate
# python3 manage.py collectstatic --noinput

# Create gunicorn log files BEFORE creating the service
sudo touch /var/log/gunicorn-access.log
sudo touch /var/log/gunicorn-error.log
sudo chown ubuntu:ubuntu /var/log/gunicorn-access.log
sudo chown ubuntu:ubuntu /var/log/gunicorn-error.log
sudo chmod 644 /var/log/gunicorn-*.log

# Set up Gunicorn systemd service
sudo tee /etc/systemd/system/gunicorn.service > /dev/null << EOF
[Unit]
Description=Gunicorn daemon for Django app
After=network.target

[Service]
User=ubuntu
Group=www-data
WorkingDirectory=/home/ubuntu/Technical_DevOps_app
ExecStart=/home/ubuntu/Technical_DevOps_app/venv/bin/gunicorn \
          --access-logfile /var/log/gunicorn-access.log \
          --error-logfile /var/log/gunicorn-error.log \
          --log-level info \
          --workers 3 \
          --bind 127.0.0.1:8000 \
          mysite.wsgi:application
EnvironmentFile=/etc/systemd/system/django.env
Restart=always

[Install]
WantedBy=multi-user.target
EOF

# Configure Nginx - CRITICAL: Keep Host header as 127.0.0.1:8000 for Django ALLOWED_HOSTS
sudo tee /etc/nginx/sites-available/django.conf > /dev/null << EOF
server {
    listen 80;
    server_name _;

    location / {
        proxy_pass http://127.0.0.1:8000;
        proxy_set_header Host 127.0.0.1:8000;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_set_header X-Forwarded-Host \$host;
    }

   # location /static/ {
   #     alias /home/ubuntu/Technical_DevOps_app/static/;
   # }

    location /health/ {
        access_log off;
        return 200 "healthy\n";
        add_header Content-Type text/plain;
    }
}
EOF

# Set permissions on application directory
sudo chown -R ubuntu:ubuntu /home/ubuntu/Technical_DevOps_app

# Start and enable services
sudo systemctl daemon-reload
sudo systemctl enable --now gunicorn
sudo systemctl enable --now nginx

# Enable Nginx site
sudo rm -f /etc/nginx/sites-enabled/default
sudo ln -sf /etc/nginx/sites-available/django.conf /etc/nginx/sites-enabled/
sudo systemctl reload nginx

# Test local deployment
echo "Testing local deployment..."
curl -I http://127.0.0.1:8000 || echo "Gunicorn test failed"
curl -I localhost || echo "Nginx test failed"

# Download CloudWatch agent
wget https://s3.amazonaws.com/amazoncloudwatch-agent/ubuntu/amd64/latest/amazon-cloudwatch-agent.deb

# Install the agent
sudo dpkg -i amazon-cloudwatch-agent.deb

# Remove any old AWS CLI installs and files
sudo rm -rf /usr/local/aws-cli /usr/local/bin/aws
rm -rf ~/aws ~/awscliv2.zip

# Download fresh AWS CLI v2
curl "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o "awscliv2.zip"

# Unzip quietly (overwrite if needed)
unzip -o awscliv2.zip

# Install or update
sudo ./aws/install --update

# Create log groups for different services (with error handling)
echo "Creating CloudWatch log groups..."
aws logs create-log-group --log-group-name /aws/ec2/django-app 2>/dev/null || echo "Log group /aws/ec2/django-app already exists"
aws logs create-log-group --log-group-name /aws/ec2/nginx-access 2>/dev/null || echo "Log group /aws/ec2/nginx-access already exists"
aws logs create-log-group --log-group-name /aws/ec2/nginx-error 2>/dev/null || echo "Log group /aws/ec2/nginx-error already exists"
aws logs create-log-group --log-group-name /aws/ec2/gunicorn 2>/dev/null || echo "Log group /aws/ec2/gunicorn already exists"

# Set retention policy (optional - 30 days)
aws logs put-retention-policy --log-group-name /aws/ec2/django-app --retention-in-days 30 2>/dev/null || true
aws logs put-retention-policy --log-group-name /aws/ec2/nginx-access --retention-in-days 30 2>/dev/null || true
aws logs put-retention-policy --log-group-name /aws/ec2/nginx-error --retention-in-days 30 2>/dev/null || true
aws logs put-retention-policy --log-group-name /aws/ec2/gunicorn --retention-in-days 30 2>/dev/null || true

# Create the configuration file
sudo tee /opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json > /dev/null << 'EOF'
{
    "agent": {
        "metrics_collection_interval": 60,
        "run_as_user": "cwagent"
    },
    "logs": {
        "logs_collected": {
            "files": {
                "collect_list": [
                    {
                        "file_path": "/var/log/nginx/access.log",
                        "log_group_name": "/aws/ec2/nginx-access",
                        "log_stream_name": "{instance_id}/nginx-access",
                        "timezone": "UTC",
                        "timestamp_format": "%d/%b/%Y:%H:%M:%S %z"
                    },
                    {
                        "file_path": "/var/log/nginx/error.log",
                        "log_group_name": "/aws/ec2/nginx-error",
                        "log_stream_name": "{instance_id}/nginx-error",
                        "timezone": "UTC"
                    },
                    {
                        "file_path": "/home/ubuntu/Technical_DevOps_app/django.log",
                        "log_group_name": "/aws/ec2/django-app",
                        "log_stream_name": "{instance_id}/django-app",
                        "timezone": "UTC"
                    },
                    {
                        "file_path": "/var/log/gunicorn-access.log",
                        "log_group_name": "/aws/ec2/gunicorn",
                        "log_stream_name": "{instance_id}/gunicorn-access",
                        "timezone": "UTC"
                    },
                    {
                        "file_path": "/var/log/gunicorn-error.log",
                        "log_group_name": "/aws/ec2/gunicorn",
                        "log_stream_name": "{instance_id}/gunicorn-error",
                        "timezone": "UTC"
                    }
                ]
            }
        }    
    },
    "metrics": {
        "namespace": "CWAgent",
        "metrics_collected": {
            "cpu": {
                "measurement": ["cpu_usage_idle", "cpu_usage_iowait", "cpu_usage_user", "cpu_usage_system"],
                "metrics_collection_interval": 60,
                "totalcpu": false
            },
            "disk": {
                "measurement": ["used_percent"],
                "metrics_collection_interval": 60,
                "resources": ["*"]
            },
            "mem": {
                "measurement": ["mem_used_percent"],
                "metrics_collection_interval": 60
            },
            "netstat": {
                "measurement": ["tcp_established", "tcp_time_wait"],
                "metrics_collection_interval": 60
            },
            "swap": {
                "measurement": ["swap_used_percent"],
                "metrics_collection_interval": 60
            }
        }
    }
}
EOF

# Create Django log file
sudo touch /home/ubuntu/Technical_DevOps_app/django.log
sudo chown ubuntu:ubuntu /home/ubuntu/Technical_DevOps_app/django.log
sudo chmod 644 /home/ubuntu/Technical_DevOps_app/django.log

# Test write permission
echo "Django app started at $(date)" >> /home/ubuntu/Technical_DevOps_app/django.log

# Create a minimal common-config.toml to prevent missing file error
sudo tee /opt/aws/amazon-cloudwatch-agent/etc/common-config.toml > /dev/null << 'EOF'
[credentials]
  shared_credential_file = ""
  profile = ""

[proxy]
  http_proxy = ""
  https_proxy = ""
  no_proxy = ""

[agent]
  debug = false
EOF

# Start the CloudWatch Agent with the configuration
sudo /opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl \
    -a fetch-config \
    -m ec2 \
    -s \
    -c file:/opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json

# Enable auto-start on boot
sudo systemctl enable amazon-cloudwatch-agent

# Add cwagent user to adm group for log access
sudo usermod -aG adm cwagent
sudo systemctl restart amazon-cloudwatch-agent

# Final deployment test
echo "Final deployment validation..."
sleep 10
curl -I localhost || echo "WARNING: Local nginx test failed"

echo "Deployment completed at $(date)"
echo "User data script finished successfully"