BEGIN;
CREATE SCHEMA IF NOT EXISTS documents;
CREATE SCHEMA IF NOT EXISTS platform;
REVOKE ALL ON SCHEMA documents, platform FROM PUBLIC, anon, authenticated;
CREATE TABLE documents.retention_policies (
 retention_policy_id UUID PRIMARY KEY DEFAULT gen_random_uuid(), policy_code VARCHAR(60) NOT NULL UNIQUE,
 policy_name VARCHAR(160) NOT NULL, description TEXT, retention_period_days INTEGER,
 disposition_action VARCHAR(20) NOT NULL DEFAULT 'REVIEW', legal_hold_allowed BOOLEAN NOT NULL DEFAULT TRUE,
 is_active BOOLEAN NOT NULL DEFAULT TRUE, created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
 created_by UUID REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 CONSTRAINT retention_days_positive_ck CHECK (retention_period_days IS NULL OR retention_period_days > 0),
 CONSTRAINT retention_action_ck CHECK (disposition_action IN ('REVIEW','ARCHIVE','DELETE')),
 CONSTRAINT retention_name_ck CHECK (btrim(policy_name)<>'')
);
CREATE TABLE documents.document_records (
 document_id UUID PRIMARY KEY DEFAULT gen_random_uuid(), document_code VARCHAR(60) NOT NULL UNIQUE,
 document_name VARCHAR(255) NOT NULL, document_type VARCHAR(60) NOT NULL, description TEXT,
 owner_user_id UUID REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 owner_organisation_id UUID REFERENCES org.organisations(organisation_id) ON DELETE RESTRICT,
 retention_policy_id UUID REFERENCES documents.retention_policies(retention_policy_id) ON DELETE RESTRICT,
 classification VARCHAR(20) NOT NULL DEFAULT 'INTERNAL', document_status VARCHAR(20) NOT NULL DEFAULT 'ACTIVE',
 current_version_no INTEGER NOT NULL DEFAULT 1, created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
 created_by UUID REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 updated_at TIMESTAMPTZ NOT NULL DEFAULT now(), updated_by UUID REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 CONSTRAINT document_owner_ck CHECK (owner_user_id IS NOT NULL OR owner_organisation_id IS NOT NULL),
 CONSTRAINT document_classification_ck CHECK (classification IN ('PUBLIC','INTERNAL','CONFIDENTIAL','RESTRICTED')),
 CONSTRAINT document_status_ck CHECK (document_status IN ('ACTIVE','ARCHIVED','PENDING_DISPOSITION','DISPOSED')),
 CONSTRAINT document_version_positive_ck CHECK (current_version_no > 0),
 CONSTRAINT document_name_ck CHECK (btrim(document_name)<>'')
);
CREATE TABLE documents.document_versions (
 document_version_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
 document_id UUID NOT NULL REFERENCES documents.document_records(document_id) ON DELETE RESTRICT,
 version_no INTEGER NOT NULL, storage_bucket VARCHAR(100) NOT NULL, storage_object_key TEXT NOT NULL,
 original_filename VARCHAR(255) NOT NULL, mime_type VARCHAR(150) NOT NULL, file_size_bytes BIGINT NOT NULL,
 checksum_sha256 VARCHAR(64) NOT NULL, version_note TEXT, uploaded_at TIMESTAMPTZ NOT NULL DEFAULT now(),
 uploaded_by UUID REFERENCES identity.profiles(user_id) ON DELETE RESTRICT, is_current BOOLEAN NOT NULL DEFAULT FALSE,
 CONSTRAINT document_version_no_uq UNIQUE(document_id,version_no),
 CONSTRAINT document_version_storage_uq UNIQUE(storage_bucket,storage_object_key),
 CONSTRAINT document_version_size_ck CHECK(file_size_bytes > 0),
 CONSTRAINT document_version_checksum_ck CHECK(checksum_sha256 ~ '^[a-fA-F0-9]{64}$'),
 CONSTRAINT document_version_no_ck CHECK(version_no > 0),
 CONSTRAINT document_version_filename_ck CHECK(btrim(original_filename)<>'')
);
CREATE UNIQUE INDEX document_one_current_version_uq ON documents.document_versions(document_id) WHERE is_current;
CREATE TABLE documents.document_access_events (
 access_event_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
 document_id UUID NOT NULL REFERENCES documents.document_records(document_id) ON DELETE RESTRICT,
 document_version_id UUID REFERENCES documents.document_versions(document_version_id) ON DELETE RESTRICT,
 actor_user_id UUID REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 event_type VARCHAR(20) NOT NULL, access_result VARCHAR(20) NOT NULL, event_at TIMESTAMPTZ NOT NULL DEFAULT now(),
 request_id UUID, ip_address INET, user_agent TEXT, reason TEXT,
 CONSTRAINT document_access_event_type_ck CHECK(event_type IN ('VIEW','DOWNLOAD','UPLOAD','REPLACE','SHARE','REVOKE','DELETE_REQUEST')),
 CONSTRAINT document_access_result_ck CHECK(access_result IN ('ALLOWED','DENIED'))
);
CREATE TABLE documents.document_legal_holds (
 legal_hold_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
 document_id UUID NOT NULL REFERENCES documents.document_records(document_id) ON DELETE RESTRICT,
 hold_reference VARCHAR(120) NOT NULL, reason TEXT NOT NULL, placed_at TIMESTAMPTZ NOT NULL DEFAULT now(),
 placed_by UUID NOT NULL REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 released_at TIMESTAMPTZ, released_by UUID REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 release_reason TEXT,
 CONSTRAINT legal_hold_release_ck CHECK (
  (released_at IS NULL AND released_by IS NULL AND release_reason IS NULL)
  OR (released_at IS NOT NULL AND released_by IS NOT NULL AND btrim(coalesce(release_reason,''))<>'')
 )
);
CREATE UNIQUE INDEX document_active_legal_hold_uq ON documents.document_legal_holds(document_id,hold_reference) WHERE released_at IS NULL;
CREATE TABLE platform.notifications (
 notification_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
 recipient_user_id UUID NOT NULL REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 notification_type VARCHAR(60) NOT NULL, title VARCHAR(200) NOT NULL, message TEXT NOT NULL,
 payload JSONB NOT NULL DEFAULT '{}'::jsonb, priority VARCHAR(12) NOT NULL DEFAULT 'NORMAL',
 notification_status VARCHAR(20) NOT NULL DEFAULT 'UNREAD', created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
 read_at TIMESTAMPTZ, expires_at TIMESTAMPTZ,
 CONSTRAINT notification_priority_ck CHECK(priority IN ('LOW','NORMAL','HIGH','URGENT')),
 CONSTRAINT notification_status_ck CHECK(notification_status IN ('UNREAD','READ','ARCHIVED')),
 CONSTRAINT notification_read_ck CHECK((notification_status='READ' AND read_at IS NOT NULL) OR notification_status<>'READ'),
 CONSTRAINT notification_title_ck CHECK(btrim(title)<>'')
);
CREATE INDEX notifications_recipient_created_idx ON platform.notifications(recipient_user_id,created_at DESC);
CREATE TABLE platform.communication_messages (
 communication_id UUID PRIMARY KEY DEFAULT gen_random_uuid(), channel VARCHAR(20) NOT NULL, direction VARCHAR(12) NOT NULL,
 sender_user_id UUID REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 recipient_user_id UUID REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 organisation_id UUID REFERENCES org.organisations(organisation_id) ON DELETE RESTRICT,
 recipient_address TEXT, subject VARCHAR(255), message_body TEXT NOT NULL, provider_name VARCHAR(80),
 provider_message_id VARCHAR(180), delivery_status VARCHAR(20) NOT NULL DEFAULT 'QUEUED',
 queued_at TIMESTAMPTZ NOT NULL DEFAULT now(), sent_at TIMESTAMPTZ, delivered_at TIMESTAMPTZ,
 failed_at TIMESTAMPTZ, failure_reason TEXT, correlation_id UUID,
 CONSTRAINT communication_channel_ck CHECK(channel IN ('IN_APP','EMAIL','SMS','WHATSAPP')),
 CONSTRAINT communication_direction_ck CHECK(direction IN ('INBOUND','OUTBOUND')),
 CONSTRAINT communication_delivery_ck CHECK(delivery_status IN ('QUEUED','SENDING','SENT','DELIVERED','FAILED','CANCELLED'))
);
CREATE UNIQUE INDEX communication_provider_message_uq ON platform.communication_messages(provider_name,provider_message_id) WHERE provider_message_id IS NOT NULL;
CREATE TABLE platform.integration_connections (
 integration_connection_id UUID PRIMARY KEY DEFAULT gen_random_uuid(), integration_code VARCHAR(80) NOT NULL UNIQUE,
 provider_name VARCHAR(120) NOT NULL, integration_type VARCHAR(30) NOT NULL,
 environment VARCHAR(15) NOT NULL DEFAULT 'SANDBOX', connection_status VARCHAR(20) NOT NULL DEFAULT 'DRAFT',
 configuration JSONB NOT NULL DEFAULT '{}'::jsonb, secret_reference TEXT, last_verified_at TIMESTAMPTZ,
 created_at TIMESTAMPTZ NOT NULL DEFAULT now(), created_by UUID REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 updated_at TIMESTAMPTZ NOT NULL DEFAULT now(), updated_by UUID REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 CONSTRAINT integration_type_ck CHECK(integration_type IN ('PAYMENT','MESSAGING','IDENTITY','ACCOUNTING','LOGISTICS','STORAGE','OTHER')),
 CONSTRAINT integration_environment_ck CHECK(environment IN ('SANDBOX','PRODUCTION')),
 CONSTRAINT integration_status_ck CHECK(connection_status IN ('DRAFT','ACTIVE','SUSPENDED','RETIRED')),
 CONSTRAINT integration_secret_reference_ck CHECK(secret_reference IS NULL OR secret_reference !~* '(password|secret|token|api[_-]?key)=')
);
CREATE TABLE platform.integration_events (
 integration_event_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
 integration_connection_id UUID REFERENCES platform.integration_connections(integration_connection_id) ON DELETE RESTRICT,
 event_type VARCHAR(80) NOT NULL, direction VARCHAR(12) NOT NULL, external_event_id VARCHAR(180),
 idempotency_key VARCHAR(180), correlation_id UUID, event_payload JSONB NOT NULL DEFAULT '{}'::jsonb,
 event_status VARCHAR(20) NOT NULL DEFAULT 'RECEIVED', attempt_count INTEGER NOT NULL DEFAULT 0,
 received_at TIMESTAMPTZ NOT NULL DEFAULT now(), processed_at TIMESTAMPTZ, last_error TEXT,
 CONSTRAINT integration_event_direction_ck CHECK(direction IN ('INBOUND','OUTBOUND')),
 CONSTRAINT integration_event_status_ck CHECK(event_status IN ('RECEIVED','PROCESSING','PROCESSED','FAILED','IGNORED')),
 CONSTRAINT integration_event_attempt_ck CHECK(attempt_count>=0)
);
CREATE UNIQUE INDEX integration_event_idempotency_uq ON platform.integration_events(integration_connection_id,idempotency_key) WHERE idempotency_key IS NOT NULL;
CREATE TABLE platform.background_jobs (
 job_id UUID PRIMARY KEY DEFAULT gen_random_uuid(), job_type VARCHAR(100) NOT NULL,
 queue_name VARCHAR(80) NOT NULL DEFAULT 'default', job_payload JSONB NOT NULL DEFAULT '{}'::jsonb,
 job_status VARCHAR(20) NOT NULL DEFAULT 'QUEUED', priority SMALLINT NOT NULL DEFAULT 5,
 attempt_count INTEGER NOT NULL DEFAULT 0, max_attempts INTEGER NOT NULL DEFAULT 5,
 available_at TIMESTAMPTZ NOT NULL DEFAULT now(), locked_at TIMESTAMPTZ, locked_by VARCHAR(120),
 started_at TIMESTAMPTZ, completed_at TIMESTAMPTZ, last_error TEXT, idempotency_key VARCHAR(180),
 created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
 CONSTRAINT background_job_status_ck CHECK(job_status IN ('QUEUED','RUNNING','SUCCEEDED','FAILED','CANCELLED')),
 CONSTRAINT background_job_attempts_ck CHECK(attempt_count>=0 AND max_attempts>0 AND attempt_count<=max_attempts),
 CONSTRAINT background_job_priority_ck CHECK(priority BETWEEN 1 AND 10),
 CONSTRAINT background_job_lock_ck CHECK((locked_at IS NULL AND locked_by IS NULL) OR (locked_at IS NOT NULL AND locked_by IS NOT NULL))
);
CREATE UNIQUE INDEX background_job_idempotency_uq ON platform.background_jobs(job_type,idempotency_key) WHERE idempotency_key IS NOT NULL;
CREATE INDEX background_jobs_ready_idx ON platform.background_jobs(queue_name,priority,available_at) WHERE job_status='QUEUED';
CREATE TABLE platform.system_settings (
 setting_id UUID PRIMARY KEY DEFAULT gen_random_uuid(), setting_key VARCHAR(120) NOT NULL UNIQUE,
 setting_value JSONB NOT NULL, setting_description TEXT, is_sensitive BOOLEAN NOT NULL DEFAULT FALSE,
 effective_from TIMESTAMPTZ NOT NULL DEFAULT now(), effective_to TIMESTAMPTZ,
 updated_at TIMESTAMPTZ NOT NULL DEFAULT now(), updated_by UUID REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 CONSTRAINT system_setting_period_ck CHECK(effective_to IS NULL OR effective_to>effective_from)
);
CREATE TABLE platform.change_records (
 change_record_id UUID PRIMARY KEY DEFAULT gen_random_uuid(), change_type VARCHAR(60) NOT NULL,
 target_type VARCHAR(100) NOT NULL, target_identifier TEXT NOT NULL, before_state JSONB, after_state JSONB,
 change_reason TEXT NOT NULL, requested_by UUID REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 approved_by UUID REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 executed_by UUID REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 requested_at TIMESTAMPTZ NOT NULL DEFAULT now(), approved_at TIMESTAMPTZ, executed_at TIMESTAMPTZ,
 change_status VARCHAR(20) NOT NULL DEFAULT 'REQUESTED',
 CONSTRAINT change_status_ck CHECK(change_status IN ('REQUESTED','APPROVED','REJECTED','EXECUTED','CANCELLED')),
 CONSTRAINT change_approval_separation_ck CHECK(approved_by IS NULL OR requested_by IS NULL OR approved_by<>requested_by)
);
CREATE OR REPLACE FUNCTION documents.prevent_document_version_mutation()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'Document versions are immutable; create a new version instead'; END; $$;
CREATE TRIGGER document_versions_immutable_trg BEFORE UPDATE OR DELETE ON documents.document_versions
FOR EACH ROW EXECUTE FUNCTION documents.prevent_document_version_mutation();
CREATE OR REPLACE FUNCTION documents.prevent_access_event_mutation()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'Document access events are append-only'; END; $$;
CREATE TRIGGER document_access_events_immutable_trg BEFORE UPDATE OR DELETE ON documents.document_access_events
FOR EACH ROW EXECUTE FUNCTION documents.prevent_access_event_mutation();
DO $$
DECLARE r RECORD;
BEGIN
 FOR r IN SELECT schemaname,tablename FROM pg_tables WHERE schemaname IN ('documents','platform')
 LOOP EXECUTE format('ALTER TABLE %I.%I ENABLE ROW LEVEL SECURITY',r.schemaname,r.tablename); END LOOP;
END $$;
REVOKE ALL ON ALL TABLES IN SCHEMA documents, platform FROM PUBLIC, anon, authenticated;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA documents, platform FROM PUBLIC, anon, authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA documents REVOKE ALL ON TABLES FROM PUBLIC, anon, authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA platform REVOKE ALL ON TABLES FROM PUBLIC, anon, authenticated;
COMMIT;