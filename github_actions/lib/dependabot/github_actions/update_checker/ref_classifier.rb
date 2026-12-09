# typed: strict
# frozen_string_literal: true

require "sorbet-runtime"

require "dependabot/git_commit_checker"
require "dependabot/github_actions/update_checker"

module Dependabot
  module GithubActions
    class UpdateChecker
      class RefClassifier
        extend T::Sig

        FULL_SHA = "full_sha"
        SHORT_SHA = "short_sha"
        DATE_TAG = "date_tag"
        PREFIXED_VERSION_TAG = "prefixed_version_tag"
        VERSION_TAG = "version_tag"
        BRANCH = "branch"

        VERSION_TAG_REGEX = %r{
          \A
          (?<prefix>(?:[A-Za-z0-9._-]+/)*(?:[A-Za-z][A-Za-z._-]*-)?[vV]?)
          (?<version>[0-9]+(?:\.[0-9]+)*(?:-[a-z0-9-]+(?:\.[a-z0-9-]+)*)?)
          \z
        }ix
        DASHED_DATE_REGEX = /\A[12][0-9]{3}-[0-9]{2}-[0-9]{2}\z/
        DATE_TAG_VERSION_REGEX = /\A[12][0-9]{3}(?:0[1-9]|1[0-2])(?:0[1-9]|[12][0-9]|3[01])\z/

        sig do
          params(
            ref: T.nilable(String),
            source_checker: Dependabot::GitCommitChecker
          ).void
        end
        def initialize(ref:, source_checker:)
          @ref = ref
          @type = T.let(classify(ref, source_checker), String)
        end

        sig { returns(String) }
        attr_reader :type

        sig { returns(T.nilable(String)) }
        attr_reader :ref

        sig { returns(T::Boolean) }
        def sha?
          [FULL_SHA, SHORT_SHA].include?(type)
        end

        sig { returns(T::Boolean) }
        def date_tag?
          type == DATE_TAG
        end

        sig { returns(T::Boolean) }
        def version_tag?
          [PREFIXED_VERSION_TAG, VERSION_TAG].include?(type)
        end

        sig { returns(T::Boolean) }
        def version_or_date_tag?
          version_tag? || date_tag?
        end

        sig { returns(T::Boolean) }
        def prefixed_version_tag?
          type == PREFIXED_VERSION_TAG
        end

        sig { returns(T::Boolean) }
        def branch?
          type == BRANCH
        end

        sig { params(tag: String).returns(T.nilable(String)) }
        def self.date_tag_version(tag)
          version = version_match(tag)&.[](:version)
          version if version&.match?(DATE_TAG_VERSION_REGEX)
        end

        sig { params(tag: String).returns(T.nilable(Dependabot::GithubActions::Version)) }
        def self.parsed_tag_version(tag)
          version = version_match(tag)&.[](:version)
          return unless version && !version.match?(DATE_TAG_VERSION_REGEX)
          return unless Dependabot::GithubActions::Version.correct?(version)

          Dependabot::GithubActions::Version.new(version)
        end

        sig { params(tag: String).returns(T.nilable(String)) }
        def self.tag_prefix(tag)
          prefix = version_prefix(tag)
          prefix&.sub(/[vV]\z/, "")
        end

        sig { params(tag: String).returns(T.nilable(String)) }
        def self.version_prefix(tag)
          match = version_match(tag)
          match && tag[0...match.begin(:version)]
        end

        sig { params(tag: String).returns(T.nilable(MatchData)) }
        def self.version_match(tag)
          return if tag.match?(DASHED_DATE_REGEX)

          tag.match(VERSION_TAG_REGEX)
        end

        sig { params(ref: String).returns(T::Boolean) }
        def self.sha_syntax?(ref)
          ref.match?(/\A[0-9a-f]{6,40}\z/)
        end

        sig { params(tag: String).returns(T::Boolean) }
        def self.tag_version?(tag)
          date_tag_version(tag) || parsed_tag_version(tag) ? true : false
        end

        sig { params(ref: String, classification: T.nilable(RefClassifier)).returns(T::Boolean) }
        def self.version_ref?(ref, classification: nil)
          classification ? classification.version_or_date_tag? : tag_version?(ref)
        end

        private

        sig do
          params(ref: T.nilable(String), source_checker: Dependabot::GitCommitChecker)
            .returns(String)
        end
        def classify(ref, source_checker)
          return BRANCH unless ref
          return FULL_SHA if ref.length == 40 && self.class.sha_syntax?(ref)
          return SHORT_SHA if self.class.sha_syntax?(ref) && source_checker.pinned_ref_looks_like_commit_sha?
          return BRANCH unless version_tag_ref?(ref, source_checker)
          return DATE_TAG if self.class.date_tag_version(ref)
          return PREFIXED_VERSION_TAG unless self.class.version_prefix(ref).to_s.empty?

          VERSION_TAG
        end

        sig { params(ref: String, source_checker: Dependabot::GitCommitChecker).returns(T::Boolean) }
        def version_tag_ref?(ref, source_checker)
          return false unless self.class.version_match(ref)

          source_checker.pinned_ref_looks_like_version? || source_checker.pinned?
        end
      end
    end
  end
end
