#!/bin/sh
# Copies the house's own integrations (hearthside_presence, hearthside_push, hearthside_voice and
# hearthside_energy) to Home Assistant over the Terminal & SSH add-on, using the deploy-only key
# ~/.ssh/homeassistant_deploy (its public key is in the add-on's authorized_keys), with voice's sentences
# (custom_sentences/en/hearthside_voice.yaml, to /config/custom_sentences/en/).
#
#   ./deploy.sh              copy the integrations and the sentences, turn them on in configuration.yaml
#                            if they aren't, check the config
#   ./deploy.sh --settings   also replace /config/hearthside_presence.yaml, /config/hearthside_push.yaml,
#                            /config/hearthside_voice.yaml, /config/hearthside_energy.yaml and
#                            /config/hearthside_alerts.yaml with this repo's copies (private/ first)
#   ./deploy.sh --restart    also restart Home Assistant (needed for code changes, not for settings, and
#                            for the first install of an integration)
#
# Settings changes need no restart: after copying them, run the action hearthside_presence.reload,
# hearthside_push.reload, hearthside_energy.reload or hearthside_voice.reload (which also has Assist read the sentences again), and
# automation.reload for the alerts (hearthside_alerts.yaml). Changed sentences alone: conversation.reload.
# This script cannot run actions itself: the SSH add-on is not allowed to. Apple's push key (the .p8
# file hearthside_push.yaml names) is not copied: put it in /config once, by hand.
# HA_HOST overrides the host (default homeassistant.local).
set -eu
cd "$(dirname "$0")"
HOST="${HA_HOST:-homeassistant.local}"
SSH="ssh -i $HOME/.ssh/homeassistant_deploy -o IdentitiesOnly=yes -o ConnectTimeout=10 root@$HOST"
INTEGRATIONS="hearthside_presence hearthside_push hearthside_voice hearthside_energy"
# The files of settings in /config: one per integration, and the alerts (automations).
SETTINGS_FILES="hearthside_presence hearthside_push hearthside_voice hearthside_energy hearthside_alerts"
# Your own settings go in private/, which git ignores: a file there is used instead of the example here.
settings_file() { if [ -f "private/$1.yaml" ]; then echo "private/$1.yaml"; else echo "$1.yaml"; fi; }
SETTINGS=0; RESTART=0
for arg in "$@"; do
  case "$arg" in
    --settings) SETTINGS=1 ;;
    --restart) RESTART=1 ;;
    *) echo "unknown option $arg" >&2; exit 2 ;;
  esac
done

echo "Copying the integrations"
# shellcheck disable=SC2086  # the list is meant to split into names
COPYFILE_DISABLE=1 tar -C custom_components --exclude __pycache__ --exclude '*.pyc' -cf - $INTEGRATIONS \
  | $SSH "mkdir -p /config/custom_components && cd /config/custom_components && rm -rf $INTEGRATIONS && tar -xf -"

# Voice's sentences, beside any others in the folder. Assist reads them at its next reload or restart.
echo "Copying the sentences"
$SSH "mkdir -p /config/custom_sentences/en && cat > /config/custom_sentences/en/hearthside_voice.yaml" \
  < custom_sentences/en/hearthside_voice.yaml

for name in $SETTINGS_FILES; do
  if [ "$SETTINGS" = 1 ] || ! $SSH "test -f /config/$name.yaml"; then
    echo "Copying $name.yaml"
    $SSH "cat > /config/$name.yaml" < "$(settings_file "$name")"
  elif ! $SSH "cat /config/$name.yaml" | diff -q - "$(settings_file "$name")" >/dev/null; then
    echo "Note: /config/$name.yaml differs from the repo's copy; kept it (use --settings to replace it)"
  fi
done

# The push key is a secret that stays out of the repo, so it can only be checked for, not copied.
KEY=$($SSH "sed -n 's/^key_file:[[:space:]]*\([^[:space:]#]*\).*/\1/p' /config/hearthside_push.yaml")
if [ -z "$KEY" ] || ! $SSH "test -f '/config/$KEY'"; then
  echo "Note: Apple's push key (/config/${KEY:-the file key_file names}) is not on Home Assistant, so no notification can be sent"
fi

# Adds an integration's line to configuration.yaml, under a comment saying what it is for.
turn_on() {
  if ! $SSH "grep -q '^$1:' /config/configuration.yaml"; then
    echo "Turning $1 on in configuration.yaml"
    $SSH "printf '\n# %s\n%s:\n' '$2' '$1' >> /config/configuration.yaml"
  fi
}
turn_on hearthside_presence "Who is home and where, for the Hearthside app (settings: hearthside_presence.yaml)"
turn_on hearthside_push "Notifications to the Hearthside app (settings: hearthside_push.yaml)"
turn_on hearthside_voice "Voice sentences for Assist, from the Hearthside app (settings: hearthside_voice.yaml)"
turn_on hearthside_energy "What electricity costs, for the Energy tab (settings: hearthside_energy.yaml)"
# The alerts are automations of their own, beside the ones made in Home Assistant's editor.
if ! $SSH "grep -q '^automation hearthside:' /config/configuration.yaml"; then
  echo "Adding the alerts (hearthside_alerts.yaml) to configuration.yaml"
  $SSH "printf '\n# The alerts sent to the Hearthside app (hearthside_alerts.yaml)\nautomation hearthside: !include hearthside_alerts.yaml\n' >> /config/configuration.yaml"
fi

echo "Checking the configuration"
$SSH 'ha core check'

if [ "$RESTART" = 1 ]; then
  echo "Restarting Home Assistant"
  $SSH 'ha core restart'
fi
