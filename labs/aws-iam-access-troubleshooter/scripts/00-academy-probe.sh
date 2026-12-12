#!/usr/bin/env bash
# Track A — AWS Academy Learner Lab (no IAM role/user creation). Uses the `academy` profile, filled from
# "AWS Details > AWS CLI" in the Learner Lab. Triggers denials the lab is known for and checks whether
# (1) the error carries an authorization id and (2) the lab role may call the troubleshooter APIs.
source "$(dirname "$0")/lib.sh"; capture
CALLER="$ACADEMY"; READER="$ACADEMY"
hdr "identity"
aws sts get-caller-identity $CALLER --output json | redact
AMI="resolve:ssm:/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
try "A1 iam:CreateUser"         aws iam create-user $CALLER --user-name "$PREFIX-probe"
try "A2 iam:CreateRole"         aws iam create-role $CALLER --role-name "$PREFIX-probe" --assume-role-policy-document '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"ec2.amazonaws.com"},"Action":"sts:AssumeRole"}]}'
try "A3 iam:CreatePolicy"       aws iam create-policy $CALLER --policy-name "$PREFIX-probe" --policy-document '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Action":"s3:ListBucket","Resource":"*"}]}'
try "A4 ec2:RunInstances big"   aws ec2 run-instances $CALLER --dry-run --instance-type p5.48xlarge --image-id "$AMI" --count 1
try "A5 ec2 other region"       aws ec2 describe-vpcs $CALLER --region eu-west-1
try "A6 iam:CreateAccountAlias" aws iam create-account-alias $CALLER --account-alias "$PREFIX-$RANDOM"
hdr "summary"
cat "$RESULTS/ids.txt" 2>/dev/null || echo "no ids captured"
