#!/usr/bin/env bash
#
# lib/release.sh — Helm argument assembly, the umbrella upgrade, and the
# post-deploy summary.
#
# Sourced, never executed.
#

if [ -n "${_BJJ_LIB_RELEASE:-}" ]; then
  return 0
fi
_BJJ_LIB_RELEASE=1

build_helm_args() {
  VALUES_ARGS=(
    --values "${UMBRELLA_CHART_DIR}/values.yaml"
    --values "$(env_values_file)"
  )

  SET_ARGS=()

  # The --skip-* flags map onto the subchart conditions declared in the
  # umbrella Chart.yaml, not onto separate releases.
  [ "$SKIP_MONGODB" = true ] && SET_ARGS+=(--set "bjj-mongodb.mongodb.enabled=false")
  [ "$SKIP_API" = true ] && SET_ARGS+=(--set "bjj-api.api.enabled=false")
  [ "$SKIP_FRONTEND" = true ] && SET_ARGS+=(--set "bjj-frontend.frontend.enabled=false")
  [ "$SKIP_SEEDER" = true ] && SET_ARGS+=(--set "seeder.enabled=false")

  if [ -n "$IMAGE_TAG" ]; then
    SET_ARGS+=(--set "bjj-api.api.image.tag=${IMAGE_TAG}")
    SET_ARGS+=(--set "bjj-frontend.frontend.image.tag=${IMAGE_TAG}")
  fi

  return 0
}

deploy_umbrella_chart() {
  log_section "Deploying Umbrella Chart"

  log_info "Release:   $RELEASE_NAME"
  log_info "Chart:     $UMBRELLA_CHART_DIR"
  log_info "Namespace: $NAMESPACE"
  log_info "Values:    values.yaml + $(basename "$(env_values_file)")"
  [ -n "$IMAGE_TAG" ] && log_info "Image tag: $IMAGE_TAG (api + frontend)"

  local helm_args=(
    upgrade --install "$RELEASE_NAME" "$UMBRELLA_CHART_DIR"
    --namespace "$NAMESPACE"
    --create-namespace
    ${VALUES_ARGS[@]+"${VALUES_ARGS[@]}"}
    ${SET_ARGS[@]+"${SET_ARGS[@]}"}
    --wait --timeout 10m
  )

  if [ "$DRY_RUN" = true ]; then
    log_dry_run "helm $(IFS=' '; echo "${helm_args[*]}")"
    echo ""
    log_info "Rendering the chart to validate it..."
    helm "${helm_args[@]}" --dry-run=client > /dev/null && log_success "Chart renders and validates"
    return 0
  fi

  if helm "${helm_args[@]}"; then
    log_success "Umbrella release deployed"
  else
    log_error "Helm upgrade failed"
    log_error "Inspect with: helm status $RELEASE_NAME --namespace $NAMESPACE"
    exit 1
  fi
}

print_deployment_summary() {
  log_section "Deployment Summary"

  echo ""
  if [ "$DRY_RUN" = true ]; then
    log_warning "DRY RUN COMPLETED - No changes were made"
  else
    log_success "BJJ Platform deployed successfully!"
  fi
  echo ""

  echo "Configuration:"
  echo "  Environment:  $ENVIRONMENT"
  echo "  Namespace:    $NAMESPACE"
  echo "  Release:      $RELEASE_NAME"
  [ -n "$IMAGE_TAG" ] && echo "  Image Tag:    $IMAGE_TAG"
  echo ""

  echo "Enabled components:"
  [ "$SKIP_MONGODB" = false ] && echo "  ✓ MongoDB"
  [ "$SKIP_API" = false ] && echo "  ✓ API"
  [ "$SKIP_FRONTEND" = false ] && echo "  ✓ Frontend"
  [ "$SKIP_SEEDER" = false ] && echo "  ✓ Seeder (post-upgrade hook)"
  [ "$SKIP_INGRESS" = false ] && echo "  ✓ Ingress Controller"
  echo ""

  if [ "$ENVIRONMENT" = "local" ]; then
    # On macOS with the Docker driver the Minikube IP sits on Docker's private
    # network and is not routable from the host, so the ingress hostnames time
    # out. Port-forwarding is the reliable path — see LOCAL_DEVELOPMENT.md §6.
    echo "Access your application:"
    echo "  kubectl port-forward -n $NAMESPACE service/bjj-frontend 8080:80"
    echo ""
    echo "  Frontend:  http://localhost:8080"
    echo "  Health:    http://localhost:8080/health"
    echo "  API proxy: http://localhost:8080/api"
    echo ""
    echo "  Direct ingress (https://app.bjj.local) only works on Linux, or with"
    echo "  a driver that exposes its network to the host."
    echo ""
  fi

  echo "Useful commands:"
  echo "  Pods:        kubectl get pods -n $NAMESPACE"
  echo "  Release:     helm status $RELEASE_NAME -n $NAMESPACE"
  echo "  API logs:    kubectl logs -n $NAMESPACE deployment/bjj-api -f"
  echo "  FE logs:     kubectl logs -n $NAMESPACE deployment/bjj-frontend -f"
  echo "  Seeder logs: kubectl logs -n $NAMESPACE -l app.kubernetes.io/component=seeder"
  echo ""
  echo "A rebuilt :local image does NOT redeploy on its own — restart it:"
  echo "  kubectl rollout restart deployment/bjj-frontend -n $NAMESPACE"
  echo ""
  echo "See scripts/README.md and bjj-platform/artifact/LOCAL_DEVELOPMENT.md (§7)."
  echo ""
}
