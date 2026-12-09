# typed: true
# frozen_string_literal: true

require "dependabot/github_actions/update_checker"

RSpec.describe Dependabot::GithubActions::UpdateChecker::RefClassifier do
  let(:ref) { "main" }
  let(:source_checker) do
    Dependabot::GitCommitChecker.new(
      dependency: Dependabot::Dependency.new(
        name: "actions/checkout",
        version: ref,
        package_manager: "github_actions",
        requirements: [{
          requirement: nil,
          groups: [],
          file: ".github/workflows/workflow.yml",
          source: { type: "git", url: "https://github.com/actions/checkout", ref: ref, branch: nil },
          metadata: {}
        }]
      ),
      credentials: []
    )
  end
  let(:sha_ref) { false }
  let(:version_ref) { false }
  let(:classifier) do
    described_class.new(ref: ref, source_checker: source_checker)
  end

  before do
    allow(source_checker).to receive_messages(
      pinned_ref_looks_like_commit_sha?: sha_ref,
      pinned_ref_looks_like_version?: version_ref
    )
  end

  context "with a full SHA" do
    let(:ref) { "a" * 40 }
    let(:sha_ref) { true }

    it "classifies the ref as a full SHA" do
      expect(classifier.type).to eq(Dependabot::GithubActions::UpdateChecker::RefClassifier::FULL_SHA)
    end
  end

  context "with a short hexadecimal SHA" do
    let(:ref) { "abc123ef" }
    let(:sha_ref) { true }

    it "classifies the ref as a short SHA" do
      expect(classifier.type).to eq(Dependabot::GithubActions::UpdateChecker::RefClassifier::SHORT_SHA)
    end
  end

  context "with an all-digit SHA that resembles a date" do
    let(:ref) { "20250101" }
    let(:sha_ref) { true }
    let(:version_ref) { true }

    it "classifies the ref as a SHA before considering its version shape" do
      expect(classifier.type).to eq(Dependabot::GithubActions::UpdateChecker::RefClassifier::SHORT_SHA)
      expect(source_checker).not_to have_received(:pinned_ref_looks_like_version?)
    end
  end

  context "with a date tag" do
    let(:ref) { "release-20250101" }
    let(:version_ref) { true }

    it "classifies the ref as a date tag" do
      expect(classifier.type).to eq(Dependabot::GithubActions::UpdateChecker::RefClassifier::DATE_TAG)
    end
  end

  context "with a v-prefixed version tag" do
    let(:ref) { "v2.0.1" }
    let(:version_ref) { true }

    it "classifies the ref as a prefixed version tag" do
      expect(classifier.type).to eq(Dependabot::GithubActions::UpdateChecker::RefClassifier::PREFIXED_VERSION_TAG)
    end
  end

  context "with a release-prefixed version tag" do
    let(:ref) { "release-2.0.1" }
    let(:version_ref) { true }

    it "classifies the ref as a prefixed version tag" do
      expect(classifier.type).to eq(Dependabot::GithubActions::UpdateChecker::RefClassifier::PREFIXED_VERSION_TAG)
    end
  end

  context "with a plain version tag" do
    let(:ref) { "2.0.1" }
    let(:version_ref) { true }

    it "classifies the ref as a plain version tag" do
      expect(classifier.type).to eq(Dependabot::GithubActions::UpdateChecker::RefClassifier::VERSION_TAG)
    end
  end

  context "with a branch" do
    let(:ref) { "main" }

    it "classifies the ref as a branch" do
      expect(classifier.type).to eq(Dependabot::GithubActions::UpdateChecker::RefClassifier::BRANCH)
    end
  end

  context "with a bare major tag" do
    let(:ref) { "3" }

    before { allow(source_checker).to receive(:pinned?).and_return(true) }

    it "classifies it as a version tag even when GitCommitChecker does not" do
      expect(classifier.type).to eq(Dependabot::GithubActions::UpdateChecker::RefClassifier::VERSION_TAG)
    end
  end

  context "with a namespaced major tag" do
    let(:ref) { "run/v3" }

    before { allow(source_checker).to receive(:pinned?).and_return(true) }

    it "classifies it as a prefixed version tag even when GitCommitChecker does not" do
      expect(classifier.type).to eq(Dependabot::GithubActions::UpdateChecker::RefClassifier::PREFIXED_VERSION_TAG)
    end
  end
end
