# frozen_string_literal: true

# Reuse the repository's read-only ASC API. Input is a pipe, never an env file or argv.
require_relative "../lib/asc_review_status"

begin
  data = JSON.parse(STDIN.read)
  client = MajiaCI::ASCReadClient.new(
    key: MajiaCI::ASCReviewStatus.normalize_private_key(data.fetch("key")),
    key_id: data.fetch("key_id"), issuer_id: data.fetch("issuer_id")
  )
  inventory = MajiaCI::ASCReviewStatus.build_inventory(
    client: client, bundle_id: data.fetch("bundle"), marketing_version: data.fetch("version")
  )
  puts JSON.generate(inventory)
rescue MajiaCI::ASCStatusError => e
  warn "ASC HTTP #{e.http_status || 'unknown'} #{e.api_error_codes.join(',')}"
  exit 1
rescue StandardError
  warn "ASC inventory failed"
  exit 1
end
