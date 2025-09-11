#!/bin/bash

# Usage: ./delete-cloudformation.sh <stack-name>

aws cloudformation delete-stack \
    --stack-name $1 \
    --region us-east-1