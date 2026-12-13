#!/bin/sh
# Deploy the site to the VPS. Standard library only: nothing is pip-installed. Touches only /var/www/dessert86, the
# dessert86web user and the dessert86web* units; it does not touch other sites or services on the server.
#   HOST=user@server SSH_KEY=~/.ssh/key website/deploy/deploy.sh
set -e
HOST=${HOST:?set HOST=user@your-server}
KEY=${SSH_KEY:?set SSH_KEY=/path/to/ssh-private-key}
D=$(cd "$(dirname "$0")/.." && pwd)
SSH="ssh -i $KEY"
$SSH $HOST 'id dessert86web >/dev/null 2>&1 || sudo useradd --system --home-dir /var/www/dessert86 --shell /usr/sbin/nologin dessert86web
  sudo mkdir -p /var/www/dessert86/data && sudo chown dessert86web:dessert86web /var/www/dessert86/data && sudo chmod 750 /var/www/dessert86/data; mkdir -p ~/dessert86-stage'
rsync -a --delete -e "$SSH" --exclude data --exclude __pycache__ --exclude '*.pyc' --exclude deploy "$D/" $HOST:dessert86-stage/
scp -i "$KEY" -q "$D"/deploy/dessert86web.service "$D"/deploy/dessert86web-backup.service "$D"/deploy/dessert86web-backup.timer $HOST:dessert86-stage-units/ 2>/dev/null || {
  $SSH $HOST 'mkdir -p ~/dessert86-stage-units'; scp -i "$KEY" -q "$D"/deploy/dessert86web.service "$D"/deploy/dessert86web-backup.service "$D"/deploy/dessert86web-backup.timer $HOST:dessert86-stage-units/; }
$SSH $HOST 'sudo rsync -rlt --delete --exclude=data --chown=root:root --chmod=D755,F644 ~/dessert86-stage/ /var/www/dessert86/
  sudo cp ~/dessert86-stage-units/* /etc/systemd/system/ && sudo systemctl daemon-reload
  sudo systemctl enable --now dessert86web.service dessert86web-backup.timer >/dev/null 2>&1; sudo systemctl restart dessert86web.service; sleep 2
  echo "service: $(systemctl is-active dessert86web)"; curl -s -o /dev/null -w "local http %{http_code}\n" http://127.0.0.1:8083/'
