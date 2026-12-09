# typed: strict
# frozen_string_literal: true

require "sorbet-runtime"

require "dependabot/git_commit_checker"
require "dependabot/github_actions/update_checker"

module Dependabot
  module GithubActions
    class UpdateChecker
      class TagRefResolver
        extend T::Sig

        DATE_TAG_VERSION_REGEX = /\A[12][0-9]{3}(?:0[1-9]|1[0-2])(?:0[1-9]|[12][0-9]|3[01])\z/
        MAJOR_VERSION_TAG_REGEX = %r{\A(?:.*/)?[vV]?(?<version>[0-9]+(?:\.[0-9]+)*(?:-[a-z0-9-]+(?:\.[a-z0-9-]+)*)?)\z}i

        sig { params(git_metadata_fetcher: Dependabot::GitMetadataFetcher).void }
        def initialize(git_metadata_fetcher:)
          @git_metadata_fetcher = git_metadata_fetcher
        end

        sig { params(commit: String, reference_tag: String).returns(T.nilable(String)) }
        def tag_for_commit(commit, reference_tag)
          matching_tags = @git_metadata_fetcher.tags_for_upload_pack.filter_map do |tag|
            tag_name = tag_name_for_ref(tag.name, reference_tag)
            next unless tag.commit_sha == commit && date_tag_version(tag_name)

            tag_name
          end
          return if matching_tags.empty?

          same_prefix_tags = matching_tags.select do |tag_name|
            comparable_tag_prefix(tag_name) == comparable_tag_prefix(reference_tag)
          end
          candidates = same_prefix_tags.empty? ? matching_tags : same_prefix_tags
          candidates.max_by { |tag_name| T.must(date_tag_version(tag_name)) }
        end

        sig do
          params(
            ref: String,
            reference_tag: String,
            source_checker: Dependabot::GitCommitChecker
          ).returns(T.nilable(String))
        end
        def date_tag_for_ref(ref, reference_tag, source_checker)
          return ref if date_tag_version(ref) && !source_checker.pinned_ref_looks_like_commit_sha?

          commit = full_commit_for(ref)
          return unless commit

          tag_for_commit(commit, reference_tag)
        end

        sig do
          params(commit: T.nilable(String), reference_tag: String, version: Gem::Version)
            .returns(T.nilable(String))
        end
        def version_tag_for_commit(commit, reference_tag, version)
          return unless commit

          tag = @git_metadata_fetcher.tags_for_upload_pack.find do |candidate|
            tag_name = tag_name_for_ref(candidate.name, reference_tag)
            candidate.commit_sha == commit &&
              tag_prefix(tag_name) == tag_prefix(reference_tag) &&
              parsed_tag_version(tag_name)&.segments == version.segments
          end
          tag && tag_name_for_ref(tag.name, reference_tag)
        end

        private

        sig { params(tag: String).returns(T.nilable(String)) }
        def date_tag_version(tag)
          version_match = tag.match(MAJOR_VERSION_TAG_REGEX) || tag.match(Dependabot::GitCommitChecker::VERSION_REGEX)
          version = version_match&.[](:version)
          version if version&.match?(DATE_TAG_VERSION_REGEX)
        end

        sig { params(tag_name: String, reference_tag: String).returns(String) }
        def tag_name_for_ref(tag_name, reference_tag)
          return tag_name unless reference_tag.start_with?("tags/")

          "tags/#{tag_name}"
        end

        sig { params(tag: String).returns(T.nilable(String)) }
        def comparable_tag_prefix(tag)
          version_match = tag.match(MAJOR_VERSION_TAG_REGEX) || tag.match(Dependabot::GitCommitChecker::VERSION_REGEX)
          return unless version_match

          T.must(tag[0...version_match.begin(:version)]).sub(/[vV]\z/, "").delete_prefix("tags/")
        end

        sig { params(tag: String).returns(T.nilable(Dependabot::GithubActions::Version)) }
        def parsed_tag_version(tag)
          version_match = tag.match(MAJOR_VERSION_TAG_REGEX) || tag.match(Dependabot::GitCommitChecker::VERSION_REGEX)
          version = version_match&.[](:version)
          return unless version && !version.match?(DATE_TAG_VERSION_REGEX)
          return unless Dependabot::GithubActions::Version.correct?(version)

          Dependabot::GithubActions::Version.new(version)
        end

        sig { params(tag: String).returns(T.nilable(String)) }
        def tag_prefix(tag)
          version_match = tag.match(MAJOR_VERSION_TAG_REGEX) || tag.match(Dependabot::GitCommitChecker::VERSION_REGEX)
          return unless version_match

          T.must(tag[0...version_match.begin(:version)]).sub(/[vV]\z/, "")
        end

        sig { params(ref: String).returns(T.nilable(String)) }
        def full_commit_for(ref)
          return ref if ref.length == 40

          commits = @git_metadata_fetcher.refs_for_upload_pack.filter_map(&:commit_sha)
          matches = commits.select { |sha| sha.start_with?(ref) }.uniq
          matches.first if matches.one?
        end
      end
    end
  end
end
