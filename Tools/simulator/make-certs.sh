#!/bin/sh
# Generates a self-signed CA + server cert for the local Hobby API simulator,
# and a mosquitto password file (user: hobby, password: test-token).
set -e
mkdir -p certs
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -keyout certs/ca.key -out certs/ca.crt -subj "/CN=NHC Simulator CA"
openssl req -newkey rsa:2048 -nodes \
    -keyout certs/server.key -out certs/server.csr -subj "/CN=localhost"
openssl x509 -req -in certs/server.csr -CA certs/ca.crt -CAkey certs/ca.key \
    -CAcreateserial -days 3650 -out certs/server.crt
rm certs/server.csr
mosquitto_passwd -c -b passwd hobby test-token
echo "Done. Start the broker with: mosquitto -c mosquitto.conf"
