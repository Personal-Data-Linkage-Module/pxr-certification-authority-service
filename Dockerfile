# Copyright 2022 NEC Corporation
# Released under the MIT license.
# https://opensource.org/licenses/mit-license.php
#

# ビルド用ステージ：開発用の依存を含めて、TypeScript をビルドする
FROM node:24.23.0-bookworm-slim AS build

WORKDIR /usr/src/app

# Install node modules (package-lock.json のとおりに入れる)
COPY package*.json ./
RUN npm ci

# Build production
COPY . ./
RUN npm run build

# 本番用ステージ：本番の依存・ビルド結果・実行時に使うファイルだけを入れる
FROM node:24.23.0-bookworm-slim

WORKDIR /usr/src/app

# OS パッケージを最新にし、実行時に使うコマンド（cron・openssl・psql）を入れる
RUN apt-get update && apt-get upgrade -y \
    && apt-get install -y --no-install-recommends cron openssl postgresql-client \
    && rm -rf /var/lib/apt/lists/*

# Install node modules (本番の依存のみ)
COPY package*.json ./
RUN npm ci --omit=dev

# ビルド結果と、実行時に使うファイル（./config、./temp、起動・証明書チェーン更新のスクリプト）
COPY --from=build /usr/src/app/dist ./dist
COPY --from=build /usr/src/app/config ./config
COPY --from=build /usr/src/app/temp ./temp
COPY --from=build /usr/src/app/starting.sh ./starting.sh
COPY --from=build /usr/src/app/create-certificate-chain.bash ./create-certificate-chain.bash

# Node.js application port binding.
EXPOSE 3012

RUN mkdir ./ca
ENV OPENSSL_CONF /usr/src/app/ca/openssl.cfg
RUN cat /etc/ssl/openssl.cnf > ./ca/openssl.cfg
RUN echo '\
[ CA_default ] \n\n\
dir             = /usr/src/app/ca \n\
certs           = $dir/certs \n\
crl_dir         = $dir/crl \n\
database        = $dir/index.txt \n\
new_certs_dir   = $dir/newcerts \n\
certificate     = $dir/ca_cert.pem \n\
serial          = $dir/serial \n\
crlnumber       = $dir/crlnumber \n\
crl             = $dir/crl.pem \n\
private_key     = $dir/private/ca_key.pem\n'\
>> ./ca/openssl.cfg

RUN mkdir ./ca/certs
RUN mkdir ./ca/crl
RUN mkdir ./ca/newcerts
RUN mkdir ./ca/private
RUN touch ./ca/index.txt
RUN touch ./ca/index.txt.attr
RUN touch ./ca/serial
RUN touch crlnumber
RUN echo "01" > ./ca/crlnumber
RUN echo "01" > ./ca/serial
RUN echo "unique_subject = yes" > ./ca/index.txt.attr
RUN openssl genrsa 2048 > ./ca/private/ca_key.pem
RUN openssl req -x509 -key ./ca/private/ca_key.pem -out ./ca/ca_cert.pem -days 36500 -subj "/C=JP/ST=<prefectures>/L=<municipalities>/O=<organization>/OU=PXR/CN=*"
RUN openssl ca -gencrl -out ./ca/crl/pxr_ca.crl

RUN mkdir ssl
RUN update-rc.d cron defaults
RUN { echo ""; } | crontab -
RUN { crontab -l; echo "*/5 * * * * bash /usr/src/app/create-certificate-chain.bash"; } | crontab -

RUN chmod +x /usr/src/app/starting.sh
CMD [ "/usr/src/app/starting.sh" ]
