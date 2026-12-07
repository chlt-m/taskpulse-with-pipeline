-- TaskPulse Mini - PostgreSQL Initialization Script
-- Aligned with services/task-service/app/models/task.py and app/schemas/task.py
-- Note: Database and user are provisioned via environment variables / Kubernetes Secrets
--       (POSTGRES_DB / DB_NAME and POSTGRES_USER / DB_USER). No credentials are stored here.

BEGIN;

CREATE TABLE IF NOT EXISTS tasks (
    id SERIAL PRIMARY KEY,
    title VARCHAR(150) NOT NULL,
    description TEXT NULL,
    status VARCHAR(20) NOT NULL DEFAULT 'todo',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT ck_tasks_title_not_blank CHECK (char_length(btrim(title)) > 0),
    CONSTRAINT ck_tasks_status_valid CHECK (status IN ('todo', 'in_progress', 'done'))
);

-- Indexes matching ORM & TaskRepository query patterns:
-- 1) Filter by status: GET /api/v1/tasks?status=...
-- 2) Default ordering: ORDER BY created_at DESC, id DESC
CREATE INDEX IF NOT EXISTS ix_tasks_status ON tasks (status);
CREATE INDEX IF NOT EXISTS ix_tasks_created_at_id_desc ON tasks (created_at DESC, id DESC);

-- Keep updated_at current even for direct SQL updates outside SQLAlchemy
CREATE OR REPLACE FUNCTION set_updated_at()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_tasks_set_updated_at ON tasks;
CREATE TRIGGER trg_tasks_set_updated_at
    BEFORE UPDATE ON tasks
    FOR EACH ROW
    EXECUTE FUNCTION set_updated_at();

COMMIT;

-- ---------------------------------------------------------------------------
-- Optional Sample Seed Data (Uncomment for local/UAT testing only)
-- ---------------------------------------------------------------------------

INSERT INTO tasks (title, description, status)
VALUES
    ('Setup local Docker Compose', 'Verify task-service, status-service, and task-ui health checks', 'done'),
    ('Configure Jenkins CI pipeline', 'Add Gitleaks and Trivy security scans', 'in_progress'),
    ('Prepare ArgoCD GitOps manifests', 'Separate uat and prod overlays', 'todo');
