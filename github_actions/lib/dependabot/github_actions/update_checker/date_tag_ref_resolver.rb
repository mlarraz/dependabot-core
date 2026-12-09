# typed: strong
# frozen_string_literal: true

require "dependabot/github_actions/update_checker"

module Dependabot
  module GithubActions
    class UpdateChecker
      class DateTagRefResolver
        extend T::Sig

        sig { params(version_comparator: VersionComparator).void }
        def initialize(version_comparator:)
          @version_comparator = version_comparator
        end

        sig do
          params(
            source_checker: Dependabot::GitCommitChecker,
            finder: LatestVersionFinder,
            latest_tag: T.nilable(Dependabot::GitTagDetails)
          ).returns(T.nilable(Dependabot::GitTagDetails))
        end
        def latest_date_tag_for_unpinned_sha(source_checker, finder, latest_tag)
          return unless source_checker.pinned_ref_looks_like_commit_sha?
          return unless latest_tag && version_comparator.date_tag?(latest_tag.tag)

          selected_tag = finder.latest_date_tag_respecting_cooldown
          return unless selected_tag&.commit_sha
          return unless tag_resolvable_sha?(source_checker, selected_tag)

          return selected_tag if matching_current_ref(source_checker, selected_tag)
          return if version_comparator.downgrade?(selected_tag, nil, source_checker)

          selected_tag
        end

        sig do
          params(
            source_checker: Dependabot::GitCommitChecker,
            tag: Dependabot::GitTagDetails
          ).returns(T.nilable(String))
        end
        def latest_date_tag_commit(source_checker, tag)
          matching_current_ref(source_checker, tag) || tag.commit_sha
        end

        sig do
          params(
            source_checker: Dependabot::GitCommitChecker,
            tag: T.nilable(Dependabot::GitTagDetails)
          ).returns(T::Boolean)
        end
        def tag_resolvable_sha?(source_checker, tag)
          return true if source_checker.local_tag_for_pinned_sha

          ref = source_checker.dependency_source_details&.ref
          !!(
            ref && tag &&
              (version_comparator.ref_has_version_tag?(ref, tag.tag, source_checker) ||
                version_comparator.version_for_current_ref(ref, tag.tag, source_checker))
          )
        end

        sig do
          params(
            source_checker: Dependabot::GitCommitChecker,
            tag: Dependabot::GitTagDetails
          ).returns(T.nilable(String))
        end
        def matching_current_ref(source_checker, tag)
          commit_sha = tag.commit_sha
          current_ref = source_checker.dependency_source_details&.ref
          return unless commit_sha && current_ref && version_comparator.same_commit?(current_ref, commit_sha)

          current_ref
        end

        sig { returns(VersionComparator) }
        attr_reader :version_comparator
      end
    end
  end
end
