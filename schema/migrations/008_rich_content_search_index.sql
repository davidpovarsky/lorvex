-- Partial expression index for the rich-content plain-text search probe
-- (`TaskRepoSearch.swift`: WHERE rich_content IS NOT NULL AND archived_at IS NULL
-- AND json_type(rich_content, '$.plainText') = 'text').
-- Leaves plain tasks (rich_content IS NULL) unindexed for near-zero write cost.
CREATE INDEX IF NOT EXISTS idx_tasks_rich_content_plain_text
    ON tasks(json_type(rich_content, '$.plainText'))
    WHERE rich_content IS NOT NULL AND archived_at IS NULL;
