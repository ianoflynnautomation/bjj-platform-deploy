# Contributing

- Use feature branches and open PRs to `main`.
- Follow conventional commits for titles (feat:, fix:, chore:, docs:).
- Keep secrets out of code and values.yaml. Use Kubernetes Secrets or Key Vault.
- For Helm changes, validate with:
```
helm lint ./bjj-platform-api/artifact
helm template bjj-api ./bjj-platform-api/artifact
```
- Update documentation in `README.md` when behavior changes.
