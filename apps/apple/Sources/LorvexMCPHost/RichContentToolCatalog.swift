import MCP

enum RichContentToolCatalog {
  static let catalogTool = Tool(
    name: "get_rich_content_catalog",
    title: "Rich Content Catalog",
    description:
      "Read the original Hanlin SDK component catalog and source syntax, document limits, and supported canonical actions before authoring task or reminder content.",
    inputSchema: .object([
      "type": .string("object"), "properties": .object([:]),
      "additionalProperties": .bool(false),
    ]),
    annotations: .init(readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false))

  static let setTool = Tool(
    name: "set_rich_content",
    title: "Set Task or Reminder Content",
    description:
      "Save editable, interactive rich content INSIDE a task, or its reminder when reminder_id is supplied. Read get_rich_content_catalog first. Supply source and plain_text together; clear:true alone removes rich content. Original task notes remain unchanged. The host supplies the original SDK catalog and record identity. Never supply a snapshot or profile.",
    inputSchema: .object([
      "type": .string("object"),
      "properties": .object([
        "id": .object(["type": .string("string"), "description": .string("Containing task UUID")]),
        "reminder_id": .object([
          "type": .string("string"), "description": .string("Optional reminder UUID belonging to the task"),
        ]),
        "source": .object(["type": .string("string"), "maxLength": .int(65536)]),
        "plain_text": .object(["type": .string("string"), "maxLength": .int(65536)]),
        "clear": .object(["type": .string("boolean")]),
        "reset_state": .object([
          "type": .string("boolean"),
          "description": .string(
            "Explicitly reset saved component values while replacing source; default false preserves them"),
        ]),
        IdempotencyKeySchema.propertyName: IdempotencyKeySchema.property,
      ]),
      "required": .array([.string("id")]),
      "additionalProperties": .bool(false),
    ]),
    annotations: .init(readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false))
}
