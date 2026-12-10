#!/bin/sh
# Cloud Run entrypoint: apply DB migrations, then serve the public API (+ e-mail courier).
set -e
kratos migrate sql -e --yes
exec kratos serve -c /etc/config/kratos/kratos.yml -c /etc/config/kratos/kratos.cloudrun.yml --watch-courier
