# ============================================================
# ClaimSight Pipeline — Lambda Trigger Function
# Purpose  : Automatically starts the Glue ETL job
#            that converts bronze CSV files to silver Parquet
# Author   : claimsight-admin
# Region   : ap-south-1 (Mumbai)
# Triggered: 1) CloudWatch schedule — 6am IST daily
#            2) S3 PUT event — new file in bronze/ folder
# ============================================================

# boto3 is the official AWS library for Python
# It lets Python talk to any AWS service (Glue, S3, Athena etc.)
# Without this import, Python has no way to contact AWS
import boto3

# json lets us package the response into a standard format
# that AWS can read and display properly
import json


def lambda_handler(event, context):
    # --------------------------------------------------------
    # This function is the ENTRY POINT of every Lambda function
    # AWS always looks for a function called "lambda_handler"
    # when Lambda wakes up — this is AWS's fixed rule
    #
    # event   : contains info about what triggered Lambda
    #           e.g. which file landed in S3, or schedule details
    # context : contains technical info about this Lambda function
    #           e.g. memory available, time remaining
    # We receive both but do not need to use them here
    # --------------------------------------------------------

    # Step 1: Create a connection to the Glue service in Mumbai
    # boto3.client() is like dialling the direct phone number
    # for a specific AWS service in a specific region
    # region_name must match where our Glue job lives (Mumbai)
    glue = boto3.client('glue', region_name='ap-south-1')

    # Step 2: Tell Glue to start the ETL job
    # start_job_run() is the command that actually presses
    # the START button on our Glue ETL job
    # JobName must exactly match the Glue job name we created
    # in Phase 4 — claimsight-csv-to-parquet
    response = glue.start_job_run(
        JobName='claimsight-csv-to-parquet'
    )

    # Step 3: Extract the Job Run ID from Glue's response
    # Every time Glue starts a job it creates a unique tracking
    # number called JobRunId — like an order tracking number
    # We save it so we can include it in our logs and response
    job_run_id = response['JobRunId']

    # Step 4: Write a success message to CloudWatch logs
    # print() in Lambda writes to CloudWatch logs automatically
    # This is our pipeline's diary entry — useful for debugging
    # This works because AWSLambdaBasicExecutionRole gives Lambda
    # permission to write to CloudWatch logs
    print(f"ClaimSight pipeline triggered successfully.")
    print(f"Glue job: claimsight-csv-to-parquet")
    print(f"Job Run ID: {job_run_id}")

    # Step 5: Return a success response
    # statusCode 200 means everything worked (standard web code)
    # This is the receipt Lambda hands back after finishing
    # It confirms the job was triggered and includes the run ID
    return {
        'statusCode': 200,
        'body': json.dumps({
            'message': 'ClaimSight Glue ETL job triggered successfully',
            'glueJob': 'claimsight-csv-to-parquet',
            'jobRunId': job_run_id
        })
    }