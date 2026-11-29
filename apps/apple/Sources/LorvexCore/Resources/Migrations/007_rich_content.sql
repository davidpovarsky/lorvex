-- Rich documents belong to the task/reminder itself. Legacy prose is retained
-- verbatim; NULL means no rich document. Never rewrite a shipped baseline.
ALTER TABLE tasks ADD COLUMN rich_content TEXT
    CHECK (rich_content IS NULL OR
           (json_valid(rich_content) AND json_type(rich_content) = 'object'));
ALTER TABLE task_reminders ADD COLUMN rich_content TEXT
    CHECK (rich_content IS NULL OR
           (json_valid(rich_content) AND json_type(rich_content) = 'object'));


-- Older binaries retained v5 fields in the opaque payload shadow. Promote the
-- exact JSON string without sanitizing text, changing clocks, or losing state.
-- Only the same live/base snapshot may be projected, matching ApplyPromote.
-- Mismatched shadows stay opaque and intact for the existing recovery path.
UPDATE tasks
SET rich_content = (
  SELECT json_extract(s.raw_payload_json, '$.rich_content')
  FROM sync_payload_shadow s
  WHERE s.entity_type = 'task' AND s.entity_id = tasks.id
    AND s.base_version = tasks.version
)
WHERE EXISTS (
  SELECT 1 FROM sync_payload_shadow s
  WHERE s.entity_type = 'task' AND s.entity_id = tasks.id
    AND s.base_version = tasks.version
    AND json_type(s.raw_payload_json, '$.rich_content') = 'text'
    AND json_valid(json_extract(s.raw_payload_json, '$.rich_content'))
    AND json_type(json_extract(s.raw_payload_json, '$.rich_content')) = 'object'
);

UPDATE task_reminders
SET rich_content = (
  SELECT json_extract(s.raw_payload_json, '$.rich_content')
  FROM sync_payload_shadow s
  WHERE s.entity_type = 'task_reminder' AND s.entity_id = task_reminders.id
    AND s.base_version = task_reminders.version
)
WHERE EXISTS (
  SELECT 1 FROM sync_payload_shadow s
  WHERE s.entity_type = 'task_reminder' AND s.entity_id = task_reminders.id
    AND s.base_version = task_reminders.version
    AND json_type(s.raw_payload_json, '$.rich_content') = 'text'
    AND json_valid(json_extract(s.raw_payload_json, '$.rich_content'))
    AND json_type(json_extract(s.raw_payload_json, '$.rich_content')) = 'object'
);
