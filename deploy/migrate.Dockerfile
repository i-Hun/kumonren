# Migrations image. Build from the repository root: docker build -f deploy/migrate.Dockerfile .
FROM postgres:18-alpine
COPY scripts/migrate.sh /migrate.sh
COPY migrations /migrations
COPY LICENSE NOTICE /licenses/
# The number of the postgres user: Kubernetes checks that it is not root.
USER 70
ENTRYPOINT ["sh", "/migrate.sh", "/migrations"]
