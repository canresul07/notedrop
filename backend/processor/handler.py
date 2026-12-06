"""NoteDrop processor Lambda (AWS) - olay tetiklemeli serverless fonksiyon.

HTTP ile degil, S3 olayiyla calisir: kullanici private bucket'a
'uploads/' altina bir dosya yukledigi anda (s3:ObjectCreated) tetiklenir.

Yaptigi is:
  1. Yuklenen dosyanin gercek boyutunu okur (head_object).
  2. Limitten buyukse dosyayi siler ve kaydi 'rejected' yapar.
  3. Degilse DynamoDB'deki kaydi 'ready' yapar, boyutu ve islenme zamanini yazar.
"""

import os
import time
import urllib.parse

import boto3

TABLE_NAME = os.environ["TABLE_NAME"]
MAX_UPLOAD_BYTES = int(os.environ.get("MAX_UPLOAD_BYTES", str(10 * 1024 * 1024)))

s3 = boto3.client("s3")
table = boto3.resource("dynamodb").Table(TABLE_NAME)


def _update_status(user_id, note_id, status, size):
    table.update_item(
        Key={"userId": user_id, "noteId": note_id},
        UpdateExpression="SET #s = :s, sizeBytes = :b, processedAt = :t",
        ConditionExpression="attribute_exists(noteId)",
        ExpressionAttributeNames={"#s": "status"},
        ExpressionAttributeValues={":s": status, ":b": size, ":t": int(time.time())},
    )


def lambda_handler(event, context):
    for record in event.get("Records", []):
        bucket = record["s3"]["bucket"]["name"]
        key = urllib.parse.unquote_plus(record["s3"]["object"]["key"])

        # Beklenen bicim: uploads/{userId}/{noteId}/{dosyaAdi}
        parts = key.split("/")
        if len(parts) < 4 or parts[0] != "uploads":
            print(f"Skipping unexpected key: {key}")
            continue
        user_id, note_id = parts[1], parts[2]

        size = s3.head_object(Bucket=bucket, Key=key)["ContentLength"]

        try:
            if size > MAX_UPLOAD_BYTES:
                s3.delete_object(Bucket=bucket, Key=key)
                _update_status(user_id, note_id, "rejected", size)
                print(f"Rejected {key}: {size} bytes")
            else:
                _update_status(user_id, note_id, "ready", size)
                print(f"Processed {key}: {size} bytes")
        except table.meta.client.exceptions.ConditionalCheckFailedException:
            # API kaydi olmadan bucket'a dosya konmus: kabul etme.
            s3.delete_object(Bucket=bucket, Key=key)
            print(f"No metadata for {key}, object deleted")

    return {"ok": True}
