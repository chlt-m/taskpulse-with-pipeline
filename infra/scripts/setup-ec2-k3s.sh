#!/usr/bin/env bash
# Retired bootstrap entry point. Use the Ansible playbook from your workstation.

set -euo pipefail

cat >&2 <<'EOF'
This bootstrap script has been retired to avoid maintaining a second,
conflicting installation path. Run Ansible from your workstation instead:

  cd infra/ansible
  cp inventory.ini.example inventory.ini
  cp group_vars/all.yml.example group_vars/all.yml
  # Set the EC2 IP, SSH key path, and a real Let's Encrypt email in those files.
  ansible-playbook -i inventory.ini site.yml
EOF

exit 1
