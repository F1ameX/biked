#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
umask 077
set -C
{
 echo "POSTGRES_PASSWORD=$(openssl rand -hex 32)"
 echo "MEDIA_SIGNING_KEY=$(openssl rand -hex 48)"
 echo 'PUBLIC_URL=http://127.0.0.1:8080'
 echo 'VALHALLA_URL='
 echo 'GEOCODER_URL='
} > .env
