# frozen_string_literal: true

require "minitest/autorun"
require "time"
require_relative "lib/asc_review_submission"

class FakeASCMutationClient
  attr_reader :calls

  def initialize
    @responses = Hash.new { |hash, key| hash[key] = [] }
    @calls = []
  end

  def enqueue(method, path, response)
    @responses[[method, path]] << response
  end

  def get(path, query = nil)
    take(:get, path, query)
  end

  def paginate(path, query = nil, max_pages: 20)
    _ = max_pages
    take(:paginate, path, query)
  end

  def post(path, payload)
    take(:post, path, payload)
  end

  def patch(path, payload)
    take(:patch, path, payload)
  end

  private

  def take(method, path, argument)
    @calls << [method, path, argument]
    response = @responses.fetch([method, path]).shift
    raise "missing fake response for #{method} #{path}" if response.nil?
    raise response if response.is_a?(Exception)

    response
  end
end

class ASCReviewSubmissionTest < Minitest::Test
  Submission = MajiaCI::ASCReviewSubmission
  APP_ID = "1234567890"
  VERSION_ID = "version-100"
  REJECTED_REVIEW_ID = "32bf7b05-f4db-4c68-8e7e-2990c1e36f61"
  REJECTED_ITEM_ID = "d6d307d7-a33e-4b58-bebc-969bf75cbbc9"

  def test_creates_review_submission_item_and_submits_existing_version
    client = prepared_client
    client.enqueue(:paginate, "/v1/apps/#{APP_ID}/reviewSubmissions", [])
    client.enqueue(:post, "/v1/reviewSubmissions", { "data" => review_submission("submission-1", "READY_FOR_REVIEW") })
    client.enqueue(:post, "/v1/reviewSubmissionItems", { "data" => { "id" => "item-1" } })
    client.enqueue(:patch, "/v1/reviewSubmissions/submission-1", {})
    client.enqueue(
      :get,
      "/v1/reviewSubmissions/submission-1",
      { "data" => review_submission("submission-1", "WAITING_FOR_REVIEW") }
    )

    summary = Submission.submit(
      client: client,
      bundle_id: "com.example.app",
      marketing_version: "1.0.0",
      submitted_at: Time.utc(2026, 9, 24, 5, 0, 0)
    )

    assert_equal true, summary["review_submitted"]
    assert_equal false, summary["no_op"]
    assert_equal "WAITING_FOR_REVIEW", summary.dig("review_submission", "state")
    assert_equal "42", summary.dig("build", "version")
    mutation_methods = client.calls.filter_map do |method, _path, _argument|
      method if %i[post patch].include?(method)
    end
    assert_equal [:post, :post, :patch], mutation_methods
    patch = client.calls.find { |method, path, _argument| method == :patch && path.end_with?("submission-1") }
    assert_equal true, patch[2].dig("data", "attributes", "submitted")
  end

  def test_reuses_ready_review_submission_that_already_contains_version
    client = prepared_client
    client.enqueue(
      :paginate,
      "/v1/apps/#{APP_ID}/reviewSubmissions",
      [review_submission("submission-1", "READY_FOR_REVIEW")]
    )
    client.enqueue(
      :paginate,
      "/v1/reviewSubmissions/submission-1/items",
      [review_item("item-1", VERSION_ID)]
    )
    client.enqueue(:patch, "/v1/reviewSubmissions/submission-1", {})
    client.enqueue(
      :get,
      "/v1/reviewSubmissions/submission-1",
      { "data" => review_submission("submission-1", "IN_REVIEW") }
    )

    summary = Submission.submit(
      client: client,
      bundle_id: "com.example.app",
      marketing_version: "1.0.0"
    )

    assert_equal "IN_REVIEW", summary.dig("review_submission", "state")
    refute client.calls.any? { |method, _path, _argument| method == :post }
    items_query = client.calls.find { |method, path, _argument| method == :paginate && path.end_with?("/items") }
    assert_equal "appStoreVersion", items_query.last["include"]
  end

  def test_submits_directly_linked_ready_draft_without_adding_version_again
    client = prepared_client(version_state: "READY_FOR_REVIEW")
    submission = review_submission("submission-1", "READY_FOR_REVIEW")
    submission["relationships"] = {
      "appStoreVersionForReview" => { "data" => { "type" => "appStoreVersions", "id" => VERSION_ID } }
    }
    client.enqueue(:paginate, "/v1/apps/#{APP_ID}/reviewSubmissions", [submission])
    client.enqueue(:patch, "/v1/reviewSubmissions/submission-1", {})
    client.enqueue(
      :get,
      "/v1/reviewSubmissions/submission-1",
      { "data" => review_submission("submission-1", "WAITING_FOR_REVIEW") }
    )

    summary = Submission.submit(client: client, bundle_id: "com.example.app", marketing_version: "1.0.0")

    assert_equal "submission-1", summary.dig("review_submission", "id")
    assert_equal "WAITING_FOR_REVIEW", summary.dig("review_submission", "state")
    submissions_query = client.calls.find { |method, path, _argument| method == :paginate && path.end_with?("/reviewSubmissions") }
    assert_equal "appStoreVersionForReview", submissions_query.last["include"]
    refute client.calls.any? { |method, path, _argument| method == :post || path.end_with?("/items") }
  end

  def test_already_submitted_version_is_an_idempotent_no_op
    client = prepared_client(version_state: "WAITING_FOR_REVIEW")
    client.enqueue(
      :paginate,
      "/v1/apps/#{APP_ID}/reviewSubmissions",
      [review_submission("submission-1", "WAITING_FOR_REVIEW")]
    )
    client.enqueue(
      :paginate,
      "/v1/reviewSubmissions/submission-1/items",
      [review_item("item-1", VERSION_ID, "WAITING_FOR_REVIEW")]
    )

    summary = Submission.submit(
      client: client,
      bundle_id: "com.example.app",
      marketing_version: "1.0.0"
    )

    assert_equal true, summary["review_submitted"]
    assert_equal true, summary["no_op"]
    assert_equal "already_submitted", summary["no_op_reason"]
    refute client.calls.any? { |method, _path, _argument| %i[post patch].include?(method) }
  end

  def test_submission_requires_an_attached_valid_build
    client = prepared_client(build_state: "FAILED")

    error = assert_raises(MajiaCI::ASCSubmissionError) do
      Submission.submit(
        client: client,
        bundle_id: "com.example.app",
        marketing_version: "1.0.0"
      )
    end

    assert_includes error.message, "not processing-complete and VALID"
    refute client.calls.any? { |method, _path, _argument| %i[post patch].include?(method) }
  end

  def test_active_review_submission_for_another_version_blocks_submission
    client = prepared_client
    client.enqueue(
      :paginate,
      "/v1/apps/#{APP_ID}/reviewSubmissions",
      [review_submission("active-submission", "IN_REVIEW")]
    )

    error = assert_raises(MajiaCI::ASCSubmissionError) do
      Submission.submit(
        client: client,
        bundle_id: "com.example.app",
        marketing_version: "1.0.0"
      )
    end

    assert_includes error.message, "another iOS review submission is active"
    refute client.calls.any? { |method, _path, _argument| %i[post patch].include?(method) }
  end

  def test_resubmits_only_the_rejected_version_item_after_verifying_the_new_build
    client = prepared_client(version_state: "REJECTED")
    enqueue_rejected_review(client, [review_item(REJECTED_ITEM_ID, VERSION_ID, "REJECTED")])
    item_path = "/v1/reviewSubmissionItems/#{REJECTED_ITEM_ID}"
    review_path = "/v1/reviewSubmissions/#{REJECTED_REVIEW_ID}"
    client.enqueue(:patch, item_path, {})
    client.enqueue(:paginate, "#{review_path}/items", [review_item(REJECTED_ITEM_ID, VERSION_ID)])
    enqueue_build(client)
    client.enqueue(:patch, review_path, {})
    client.enqueue(:get, review_path, { "data" => review_submission(REJECTED_REVIEW_ID, "WAITING_FOR_REVIEW") })
    enqueue_build(client)

    summary = resubmit(client)

    assert_equal true, summary["review_submitted"]
    assert_equal false, summary["no_op"]
    assert_equal({ "id" => REJECTED_REVIEW_ID, "state" => "WAITING_FOR_REVIEW" }, summary["review_submission"])
    assert_equal "resolved", summary.dig("resubmission", "item_resolution")
    assert_equal [:get, "/v1/builds/build-42"], client.calls.last.take(2)
    assert_equal [
      [item_path, { "resolved" => true }],
      [review_path, { "submitted" => true }]
    ], client.calls.filter_map { |method, path, arg| [path, arg.dig("data", "attributes")] if method == :patch }
    refute client.calls.any? { |method, _path, _arg| method == :post }
  end

  def test_resubmission_retry_submits_an_item_already_resolved
    client = prepared_client(version_state: "READY_FOR_REVIEW")
    item = review_item(REJECTED_ITEM_ID, VERSION_ID)
    item.fetch("relationships")["appEvent"] = { "data" => nil }
    enqueue_rejected_review(client, [item])
    enqueue_build(client)
    review_path = "/v1/reviewSubmissions/#{REJECTED_REVIEW_ID}"
    client.enqueue(:patch, review_path, {})
    client.enqueue(:get, review_path, { "data" => review_submission(REJECTED_REVIEW_ID, "WAITING_FOR_REVIEW") })
    enqueue_build(client)

    summary = resubmit(client)
    assert_equal true, summary["review_submitted"]
    assert_equal "already_ready", summary.dig("resubmission", "item_resolution")
    assert_equal [review_path], client.calls.filter_map { |method, path, _arg| path if method == :patch }
  end

  def test_resubmission_rejects_the_wrong_build_or_additional_items
    wrong_build_client = prepared_client(version_state: "REJECTED")
    wrong_build = assert_raises(MajiaCI::ASCSubmissionError) { resubmit(wrong_build_client, expected_build_number: "43") }
    assert_includes wrong_build.message, "unexpired build 43"

    multi_item_client = prepared_client(version_state: "REJECTED")
    enqueue_rejected_review(multi_item_client, [
      review_item(REJECTED_ITEM_ID, VERSION_ID, "REJECTED"),
      review_item("item-2", "other-version", "REJECTED")
    ])
    multi_item = assert_raises(MajiaCI::ASCSubmissionError) { resubmit(multi_item_client) }
    assert_includes multi_item.message, "only the exact App Store version item"

    mutations = (wrong_build_client.calls + multi_item_client.calls).select { |method, _path, _arg| %i[post patch].include?(method) }
    assert_empty mutations
  end

  def test_resubmission_rejects_unverified_or_populated_relationships_before_mutating
    cases = [
      [{ "links" => { "self" => "/v1/reviewSubmissionItems/#{REJECTED_ITEM_ID}/relationships/appEvent" } },
       "unverified relationship data"],
      [{ "data" => { "type" => "appEvents", "id" => "event-1" } }, "links to other material"]
    ]
    cases.each do |relationship, expected_error|
      client = prepared_client(version_state: "REJECTED")
      item = review_item(REJECTED_ITEM_ID, VERSION_ID, "REJECTED")
      item.fetch("relationships")["appEvent"] = relationship
      enqueue_rejected_review(client, [item])

      error = assert_raises(MajiaCI::ASCSubmissionError) { resubmit(client) }

      assert_includes error.message, expected_error
      refute client.calls.any? { |method, _path, _arg| %i[post patch].include?(method) }
    end
  end

  def test_resubmission_does_not_submit_when_the_item_is_still_rejected
    client = prepared_client(version_state: "REJECTED")
    rejected_item = review_item(REJECTED_ITEM_ID, VERSION_ID, "REJECTED")
    enqueue_rejected_review(client, [rejected_item])
    item_path = "/v1/reviewSubmissionItems/#{REJECTED_ITEM_ID}"
    client.enqueue(:patch, item_path, {})
    client.enqueue(:paginate, "/v1/reviewSubmissions/#{REJECTED_REVIEW_ID}/items", [rejected_item])

    error = assert_raises(MajiaCI::ASCSubmissionError) { resubmit(client) }

    assert_includes error.message, "not ready for resubmission"
    assert_equal [item_path], client.calls.filter_map { |method, path, _arg| path if method == :patch }
  end

  def test_standalone_workflow_selects_app_and_version_without_signing_or_upload
    text = File.read(File.expand_path("../workflows/asc-submit-review.yml", __dir__), encoding: "UTF-8")

    %w[
      tripcost-production hearthio-production sdpacket-production photo-production
      plotproof_lab-production
    ].each do |environment|
      assert_includes text, "- #{environment}"
    end
    assert_includes text, "marketing_version:"
    assert_includes text, "environment: ${{ inputs.app_environment }}"
    assert_includes text, "if: ${{ github.ref == 'refs/heads/main' }}"
    assert_includes text, "group: majia-asc-${{ inputs.app_environment }}-${{ github.repository }}"
    assert_includes text, "ruby .github/scripts/submit-asc-review.rb"
    assert_includes text, "ASC_API_KEY_P8: ${{ secrets.ASC_API_KEY_P8 }}"
    refute_includes text, "IOS_DISTRIBUTION_P12_BASE64"
    refute_includes text, "IOS_APPSTORE_PROFILE_BASE64"
    refute_includes text, "upload_to_asc"
  end

  def test_release_workflows_use_the_same_submission_script_after_store_preparation
    workflows = {
      "photo-ios-ci.yml" => "photo-production",
      "tripcost-ios-release.yml" => "tripcost-production",
      "donesome-ios-release.yml" => "hearthio-production",
      "sdpacket-ios-release.yml" => "sdpacket-production",
      "plotproof-lab-ios-release.yml" => "plotproof_lab-production"
    }
    workflows.each do |name, environment|
      text = File.read(File.expand_path("../workflows/#{name}", __dir__), encoding: "UTF-8")
      assert_includes text, "group: majia-asc-#{environment}-${{ github.repository }}"
      assert_includes text, 'submit_to_review: "false"'
      assert_includes text, "if: ${{ inputs.submit }}"
      assert_includes text, "ruby .github/scripts/submit-asc-review.rb"
      assert_includes text, "--marketing-version \"$MARKETING_VERSION\""
      assert_includes text, "REVIEW_SUBMITTED: ${{ steps.submit_review.outputs.review_submitted }}"
    end
  end

  private

  def resubmit(client, expected_build_number: "42")
    Submission.submit(
      client: client,
      bundle_id: "com.example.app",
      marketing_version: "1.0.0",
      resubmit_review_id: REJECTED_REVIEW_ID,
      expected_build_number: expected_build_number
    )
  end

  def enqueue_rejected_review(client, items)
    client.enqueue(:paginate, "/v1/apps/#{APP_ID}/reviewSubmissions", [review_submission(REJECTED_REVIEW_ID, "UNRESOLVED_ISSUES")])
    client.enqueue(:paginate, "/v1/reviewSubmissions/#{REJECTED_REVIEW_ID}/items", items)
  end

  def prepared_client(version_state: "PREPARE_FOR_SUBMISSION", build_state: "VALID")
    client = FakeASCMutationClient.new
    client.enqueue(:paginate, "/v1/apps", [app])
    client.enqueue(
      :paginate,
      "/v1/apps/#{APP_ID}/appStoreVersions",
      [version("1.0.0", version_state)]
    )
    enqueue_build(client, build_state: build_state)
    client
  end

  def enqueue_build(client, build_state: "VALID")
    client.enqueue(
      :get,
      "/v1/appStoreVersions/#{VERSION_ID}/relationships/build",
      { "data" => { "type" => "builds", "id" => "build-42" } }
    )
    client.enqueue(
      :get,
      "/v1/builds/build-42",
      {
        "data" => {
          "type" => "builds",
          "id" => "build-42",
          "attributes" => {
            "version" => "42",
            "processingState" => build_state,
            "uploadedDate" => "2026-09-24T04:00:00Z",
            "expired" => false
          }
        }
      }
    )
  end

  def app
    {
      "type" => "apps",
      "id" => APP_ID,
      "attributes" => { "name" => "Example", "bundleId" => "com.example.app" }
    }
  end

  def version(number, state)
    {
      "type" => "appStoreVersions",
      "id" => VERSION_ID,
      "attributes" => {
        "platform" => "IOS",
        "versionString" => number,
        "appVersionState" => state,
        "createdDate" => "2026-09-24T03:00:00Z"
      }
    }
  end

  def review_submission(id, state)
    {
      "type" => "reviewSubmissions",
      "id" => id,
      "attributes" => { "platform" => "IOS", "state" => state }
    }
  end

  def review_item(id, version_id, state = "READY_FOR_REVIEW")
    {
      "type" => "reviewSubmissionItems",
      "id" => id,
      "attributes" => { "state" => state },
      "relationships" => {
        "appStoreVersion" => { "data" => { "type" => "appStoreVersions", "id" => version_id } }
      }
    }
  end
end
