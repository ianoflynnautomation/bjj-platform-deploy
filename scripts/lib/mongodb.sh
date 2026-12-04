#!/usr/bin/env bash
#
# lib/mongodb.sh — MongoDB StatefulSet volumeClaimTemplates preflight.
#
# A StatefulSet's volumeClaimTemplates are immutable. The mongodb subchart
# stamps helm.sh/chart and app.kubernetes.io/version labels onto its VCT, so any
# subchart version bump changes them and every later `helm upgrade` fails with:
#
#   StatefulSet.apps "bjj-mongodb" is invalid: spec: Forbidden: updates to
#   statefulset spec for fields other than 'replicas', 'ordinals', 'template',
#   'updateStrategy', 'revisionHistoryLimit',
#   'persistentVolumeClaimRetentionPolicy' and 'minReadySeconds' are forbidden
#
# Recreating the StatefulSet with --cascade=orphan clears it: the running pod
# and the PVC both survive, and the new StatefulSet re-adopts the pod by
# selector. Deleting a StatefulSet never deletes PVCs built from its VCT.
#
# Sourced, never executed.
#

if [ -n "${_BJJ_LIB_MONGODB:-}" ]; then
  return 0
fi
_BJJ_LIB_MONGODB=1

check_mongodb_sts_drift() {
  if [ "$SKIP_MONGODB" = true ]; then
    return 0
  fi

  if ! kubectl get statefulset "$MONGODB_STS_NAME" --namespace "$NAMESPACE" &>/dev/null; then
    # Nothing live yet — the upgrade will create it fresh.
    return 0
  fi

  log_section "MongoDB StatefulSet Preflight"

  local live rendered
  live=$(kubectl get statefulset "$MONGODB_STS_NAME" --namespace "$NAMESPACE" \
    -o jsonpath='{.spec.volumeClaimTemplates}' 2>/dev/null || echo "")
  rendered=$(helm_template_output | extract_mongodb_vct || echo "")

  if [ -z "$live" ] || [ -z "$rendered" ]; then
    log_warning "Could not compare volumeClaimTemplates, skipping preflight"
    return 0
  fi

  if vct_matches "$live" "$rendered"; then
    log_success "MongoDB volumeClaimTemplates unchanged"
    return 0
  fi

  log_warning "MongoDB volumeClaimTemplates have drifted from the live StatefulSet."
  log_warning "StatefulSet volumeClaimTemplates are immutable — the upgrade will fail."

  if [ "$DRY_RUN" = true ]; then
    log_dry_run "Would recreate the StatefulSet with --cascade=orphan"
    return 0
  fi

  if [ "$REPAIR_MONGODB_STS" = false ]; then
    log_error ""
    log_error "Re-run with --repair-mongodb-sts, or recreate it manually:"
    log_error "  kubectl delete statefulset $MONGODB_STS_NAME -n $NAMESPACE --cascade=orphan"
    log_error ""
    log_error "The pod keeps running and the PVC (your data) is retained."
    exit 1
  fi

  log_info "Recreating the StatefulSet (--cascade=orphan keeps the pod and PVC)..."
  kubectl delete statefulset "$MONGODB_STS_NAME" --namespace "$NAMESPACE" --cascade=orphan
  log_success "StatefulSet removed; the upgrade will recreate and re-adopt the pod"
}

helm_template_output() {
  helm template "$RELEASE_NAME" "$UMBRELLA_CHART_DIR" \
    --namespace "$NAMESPACE" \
    ${VALUES_ARGS[@]+"${VALUES_ARGS[@]}"} \
    ${SET_ARGS[@]+"${SET_ARGS[@]}"} 2>/dev/null
}

extract_mongodb_vct() {
  python3 -c '
import re, sys
docs = sys.stdin.read().split("\n---\n")
for d in docs:
    if "kind: StatefulSet" not in d:
        continue
    if not re.search(r"^\s+name:\s+'"$MONGODB_STS_NAME"'\s*$", d, re.M):
        continue
    i = d.find("volumeClaimTemplates")
    if i != -1:
        print(d[i:])
    break
'
}

# Compares the VCT label sets, which is what actually triggers the rejection.
vct_matches() {
  local live="$1" rendered="$2"
  python3 - "$live" "$rendered" <<'PY'
import json, re, sys

live_raw, rendered_raw = sys.argv[1], sys.argv[2]

try:
    live = json.loads(live_raw)
except json.JSONDecodeError:
    sys.exit(0)  # cannot tell; assume match and let Helm decide

live_labels = set()
for vct in live:
    for k, v in (vct.get("metadata", {}).get("labels") or {}).items():
        live_labels.add(f"{k}={v}")

rendered_labels = set()
in_labels = False
label_indent = None
for line in rendered_raw.splitlines():
    if re.match(r"^\s*labels:\s*$", line):
        in_labels = True
        label_indent = len(line) - len(line.lstrip())
        continue
    if in_labels:
        indent = len(line) - len(line.lstrip())
        m = re.match(r"^\s*([\w./-]+):\s*(.*?)\s*$", line)
        if not line.strip() or indent <= label_indent or not m:
            in_labels = False
            continue
        rendered_labels.add(f"{m.group(1)}={m.group(2).strip(chr(34)).strip(chr(39))}")

sys.exit(0 if live_labels == rendered_labels else 1)
PY
}
