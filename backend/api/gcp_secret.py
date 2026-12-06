"""Google Cloud Secret Manager'dan secret okuma (AWS Lambda icinden, sifresiz).

Iki bulutun konustugu yer burasi:
  1. Lambda'nin kendi AWS kimligi (gecici AWS anahtarlari, Lambda ortaminda hazir) ile
     imzali bir "AWS GetCallerIdentity" istegi hazirlanir.
  2. Google STS bu istegi AWS'ye dogrulatir ve karsiliginda kisa omurlu bir Google token verir
     (Workload Identity Federation). Hicbir yerde Google sifresi/anahtar dosyasi YOK.
  3. Bu token ile Secret Manager'dan secret'in degeri okunur.
Google tarafinda sadece "notedrop-api-lambda" rolune bu secret'i okuma izni verilmistir.
"""

import base64
import os

import google.auth
from google.auth.transport.requests import AuthorizedSession

_cached_value = None


def _credentials():
    region = os.environ.get("AWS_REGION", "eu-central-1")
    info = {
        "type": "external_account",
        "audience": os.environ["GCP_WIF_AUDIENCE"],
        "subject_token_type": "urn:ietf:params:aws:token-type:aws4_request",
        "token_url": "https://sts.googleapis.com/v1/token",
        "credential_source": {
            "environment_id": "aws1",
            "region_url": "http://169.254.169.254/latest/meta-data/placement/availability-zone",
            "url": "http://169.254.169.254/latest/meta-data/iam/security-credentials",
            "regional_cred_verification_url": f"https://sts.{region}.amazonaws.com?Action=GetCallerIdentity&Version=2011-06-15",
        },
    }
    creds, _ = google.auth.load_credentials_from_dict(
        info, scopes=["https://www.googleapis.com/auth/cloud-platform"]
    )
    return creds


def get_secret():
    """Secret'i ilk cagrida okur, sonra bellekte tutar (her istekte Google'a gitmez)."""
    global _cached_value
    if _cached_value is None:
        name = os.environ["GCP_SECRET_NAME"]  # projects/<no>/secrets/<id>
        url = f"https://secretmanager.googleapis.com/v1/{name}/versions/latest:access"
        resp = AuthorizedSession(_credentials()).get(url, timeout=8)
        resp.raise_for_status()
        _cached_value = base64.b64decode(resp.json()["payload"]["data"])
    return _cached_value
