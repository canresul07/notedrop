output "api_url" {
  value = aws_apigatewayv2_stage.default.invoke_url
}

output "uploads_bucket" {
  value = aws_s3_bucket.uploads.bucket
}

output "dynamodb_table" {
  value = aws_dynamodb_table.notes.name
}
