"""NoteDrop API Lambda (AWS).

API Gateway (HTTP API) -> bu fonksiyon. Token dogrulamasini API Gateway'in JWT
authorizer'i yapar; buraya sadece imzasi, issuer'i ve audience'i dogrulanmis
istekler gelir. Biz de token icindeki claim'leri (oid, name) okuruz.

Rotalar:
  GET    /notes                      -> kullanicinin notlarini listeler (DynamoDB)
  POST   /notes                      -> yeni not kaydi + S3'e yukleme icin presigned PUT URL
  GET    /notes/{noteId}/download    -> indirme icin presigned GET URL
  DELETE /notes/{noteId}             -> notu ve dosyasini siler
  POST   /notes/{noteId}/share       -> 24 saat gecerli paylasim linki uretir
  GET    /shared/{token}             -> (girissiz) imzali linki dogrular, dosyaya yonlendirir

Paylasim linkleri HMAC ile imzalanir. Imza anahtari kodda degil, Google Cloud
Secret Manager'da durur (bkz. gcp_secret.py).
"""

import base64
import hashlib
import hmac
import json
import os
import re
import time
import uuid

import boto3
from boto3.dynamodb.conditions import Key
from botocore.config import Config

from gcp_secret import get_secret

REGION = os.environ.get("AWS_REGION", "eu-central-1")
TABLE_NAME = os.environ["TABLE_NAME"]
BUCKET_NAME = os.environ["BUCKET_NAME"]
MAX_UPLOAD_BYTES = int(os.environ.get("MAX_UPLOAD_BYTES", str(10 * 1024 * 1024)))
URL_TTL_SECONDS = 300  # presigned URL'ler 5 dakika gecerli
SHARE_TTL_SECONDS = 24 * 3600  # paylasim linkleri 24 saat gecerli

table = boto3.resource("dynamodb").Table(TABLE_NAME)

# Bolgesel endpoint + SigV4: presigned URL'nin tarayicida dogrudan calismasi icin.
s3 = boto3.client(
    "s3",
    region_name=REGION,
    endpoint_url=f"https://s3.{REGION}.amazonaws.com",
    config=Config(signature_version="s3v4", s3={"addressing_style": "virtual"}),
)


def _response(status, body):
    return {
        "statusCode": status,
        "headers": {"Content-Type": "application/json"},
        "body": json.dumps(body, default=str),
    }


def _current_user(event):
    """Kimlik bilgisini token claim'lerinden al.

    GUVENLIK NOTU: Kullanici kimligini ASLA istek govdesinden (body) ya da
    query string'den almiyoruz; onlari kullanici istedigi gibi degistirebilir.
    Sadece API Gateway'in dogruladigi JWT'nin claim'lerine guveniyoruz.
    'oid' = Entra ID'deki kullanicinin degismeyen nesne kimligi.
    """
    claims = (
        event.get("requestContext", {})
        .get("authorizer", {})
        .get("jwt", {})
        .get("claims", {})
    )
    user_id = claims.get("oid") or claims.get("sub")
    if not user_id:
        return None, None
    return user_id, claims.get("name") or claims.get("preferred_username") or "user"


def _safe_file_name(name):
    name = os.path.basename(name or "file")
    name = re.sub(r"[^A-Za-z0-9._-]", "_", name)
    return name[:120] or "file"


def list_notes(user_id):
    result = table.query(KeyConditionExpression=Key("userId").eq(user_id))
    items = sorted(result.get("Items", []), key=lambda i: i.get("createdAt", 0), reverse=True)
    notes = [
        {
            "noteId": i["noteId"],
            "title": i.get("title", ""),
            "fileName": i.get("fileName", ""),
            "status": i.get("status", "unknown"),
            "sizeBytes": int(i.get("sizeBytes", 0)),
            "createdAt": int(i.get("createdAt", 0)),
        }
        for i in items
    ]
    return _response(200, {"notes": notes})


def create_note(user_id, user_name, event):
    try:
        body = json.loads(event.get("body") or "{}")
    except json.JSONDecodeError:
        return _response(400, {"error": "Invalid JSON"})

    title = str(body.get("title", "")).strip()[:100]
    file_name = _safe_file_name(body.get("fileName"))
    content_type = str(body.get("contentType") or "application/octet-stream")[:100]
    size = int(body.get("size") or 0)

    if not title:
        return _response(400, {"error": "Title is required"})
    if size <= 0 or size > MAX_UPLOAD_BYTES:
        return _response(400, {"error": f"File must be between 1 byte and {MAX_UPLOAD_BYTES} bytes"})

    note_id = uuid.uuid4().hex
    s3_key = f"uploads/{user_id}/{note_id}/{file_name}"

    table.put_item(
        Item={
            "userId": user_id,
            "noteId": note_id,
            "title": title,
            "fileName": file_name,
            "contentType": content_type,
            "s3Key": s3_key,
            "ownerName": user_name,
            "status": "uploading",  # processor Lambda dosya gelince 'ready' yapar
            "createdAt": int(time.time()),
        }
    )

    upload_url = s3.generate_presigned_url(
        "put_object",
        Params={"Bucket": BUCKET_NAME, "Key": s3_key, "ContentType": content_type},
        ExpiresIn=URL_TTL_SECONDS,
    )
    return _response(201, {"noteId": note_id, "uploadUrl": upload_url, "contentType": content_type})


def _get_own_note(user_id, note_id):
    # Anahtar (userId, noteId): baskasinin notunu okumak mumkun degil,
    # cunku userId her zaman token'dan geliyor.
    return table.get_item(Key={"userId": user_id, "noteId": note_id}).get("Item")


def download_note(user_id, note_id):
    item = _get_own_note(user_id, note_id)
    if not item:
        return _response(404, {"error": "Note not found"})
    if item.get("status") != "ready":
        return _response(409, {"error": "File is not ready yet"})
    url = s3.generate_presigned_url(
        "get_object",
        Params={
            "Bucket": BUCKET_NAME,
            "Key": item["s3Key"],
            "ResponseContentDisposition": f'attachment; filename="{item["fileName"]}"',
        },
        ExpiresIn=URL_TTL_SECONDS,
    )
    return _response(200, {"downloadUrl": url})


def delete_note(user_id, note_id):
    item = _get_own_note(user_id, note_id)
    if not item:
        return _response(404, {"error": "Note not found"})
    s3.delete_object(Bucket=BUCKET_NAME, Key=item["s3Key"])
    table.delete_item(Key={"userId": user_id, "noteId": note_id})
    return _response(200, {"deleted": note_id})


def _b64(data):
    return base64.urlsafe_b64encode(data).decode().rstrip("=")


def _unb64(text):
    return base64.urlsafe_b64decode(text + "=" * (-len(text) % 4))


def share_note(user_id, note_id, event):
    item = _get_own_note(user_id, note_id)
    if not item:
        return _response(404, {"error": "Note not found"})
    if item.get("status") != "ready":
        return _response(409, {"error": "File is not ready yet"})
    expires = int(time.time()) + SHARE_TTL_SECONDS
    payload = f"{user_id}|{note_id}|{expires}".encode()
    signature = hmac.new(get_secret(), payload, hashlib.sha256).digest()
    token = _b64(payload) + "." + _b64(signature)
    domain = event.get("requestContext", {}).get("domainName", "")
    return _response(200, {"shareUrl": f"https://{domain}/shared/{token}", "expiresAt": expires})


def open_shared(token):
    try:
        payload_b64, sig_b64 = token.split(".", 1)
        payload = _unb64(payload_b64)
        expected = hmac.new(get_secret(), payload, hashlib.sha256).digest()
        # Sabit zamanli karsilastirma: imzayi tahmin etmeye karsi.
        if not hmac.compare_digest(expected, _unb64(sig_b64)):
            return _response(403, {"error": "Invalid link"})
        user_id, note_id, expires = payload.decode().split("|")
        if int(expires) < time.time():
            return _response(410, {"error": "Link expired"})
    except (ValueError, UnicodeDecodeError):
        return _response(400, {"error": "Malformed link"})

    item = _get_own_note(user_id, note_id)
    if not item or item.get("status") != "ready":
        return _response(404, {"error": "Note not found"})
    url = s3.generate_presigned_url(
        "get_object",
        Params={
            "Bucket": BUCKET_NAME,
            "Key": item["s3Key"],
            "ResponseContentDisposition": f'attachment; filename="{item["fileName"]}"',
        },
        ExpiresIn=URL_TTL_SECONDS,
    )
    return {"statusCode": 302, "headers": {"Location": url}, "body": ""}


def lambda_handler(event, context):
    route = event.get("routeKey", "")
    params = event.get("pathParameters") or {}

    # Tek girissiz rota: imzasi gecerli paylasim linki.
    if route == "GET /shared/{token}":
        return open_shared(params.get("token", ""))

    user_id, user_name = _current_user(event)
    if not user_id:
        return _response(401, {"error": "Unauthorized"})

    note_id = params.get("noteId", "")

    if route == "GET /notes":
        return list_notes(user_id)
    if route == "POST /notes":
        return create_note(user_id, user_name, event)
    if route == "GET /notes/{noteId}/download":
        return download_note(user_id, note_id)
    if route == "DELETE /notes/{noteId}":
        return delete_note(user_id, note_id)
    if route == "POST /notes/{noteId}/share":
        return share_note(user_id, note_id, event)
    return _response(404, {"error": "Route not found"})
