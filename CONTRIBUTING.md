# Contributing

Use GitHub issues for bugs and proposals, and pull requests for changes. Report
suspected vulnerabilities privately as described in [SECURITY.md](SECURITY.md).

For a bug report, include the Gangline version or revision, `swift --version`,
the OS and architecture, and a small reproducer. For optimisation or
performance issues, include the backend, build configuration and workload.

Keep pull requests focused and add tests for changes in behaviour. Update the
DocC guides or examples when changing public usage. Run `scripts/preflight.sh`
and the checks relevant to the change; [validation instructions](docs/VALIDATION.md)
explain how to run tests, check code generation and build the documentation.

Contributions to Gangline are submitted under the
[Apache License 2.0](LICENSE).
