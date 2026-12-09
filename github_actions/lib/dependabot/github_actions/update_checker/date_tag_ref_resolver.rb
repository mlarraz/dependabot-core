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
            latest_tag: T.nilable(Dependabot::GitTagDetails),
            classification: T.nilable(RefClassifier)
          ).returns(T.nilable(Dependabot::GitTagDetails))
        end
        def latest_date_tag_for_unpinned_sha(source_checker, finder, latest_tag, classification: nil)
          current_ref = source_checker.dependency_source_details&.ref
          classification ||= version_comparator.ref_classifier(source_checker, ref: current_ref)
          return unless classification.sha?
          return unless date_tag_candidate?(latest_tag)

          selected_tag = finder.latest_date_tag_respecting_cooldown
          return unless selected_tag&.commit_sha
          return unless tag_resolvable_sha?(source_checker, selected_tag, classification: classification)

          return selected_tag if matching_current_ref(source_checker, selected_tag)
          return if version_comparator.downgrade?(
            selected_tag,
            current_ref,
            source_checker,
            classification: classification
          )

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
            finder: LatestVersionFinder,
            classification: RefClassifier,
            fallback: T.proc.returns(T.nilable(String))
          ).returns(T.nilable(String))
        end
        def latest_commit_sha(source_checker, finder, classification:, fallback:)
          latest_tag = finder.latest_version_tag
          return unless latest_tag

          latest = latest_release_for_unpinned_sha(source_checker, finder)
          return latest_commit_for_unpinned_sha(source_checker, finder, classification, latest_tag, latest) if latest

          latest_commit_for_pinned_sha(source_checker, finder, classification, fallback)
        end

        sig do
          params(
            source_checker: Dependabot::GitCommitChecker,
            tag: T.nilable(Dependabot::GitTagDetails),
            classification: T.nilable(RefClassifier)
          ).returns(T::Boolean)
        end
        def tag_resolvable_sha?(source_checker, tag, classification: nil)
          return true if source_checker.local_tag_for_pinned_sha

          ref = source_checker.dependency_source_details&.ref
          classification ||= version_comparator.ref_classifier(source_checker, ref: ref)
          !!(
            ref && tag &&
              (version_comparator.ref_has_version_tag?(
                ref,
                tag.tag,
                source_checker,
                classification: classification
              ) ||
                version_comparator.version_for_current_ref(
                  ref,
                  tag.tag,
                  source_checker,
                  classification: classification
                ))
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

        sig { params(tag: T.nilable(Dependabot::GitTagDetails)).returns(T::Boolean) }
        def date_tag_candidate?(tag)
          !!(tag && version_comparator.date_tag?(tag.tag))
        end

        sig { returns(VersionComparator) }
        attr_reader :version_comparator

        private

        sig { params(source_checker: Dependabot::GitCommitChecker, finder: LatestVersionFinder).returns(T.nilable(String)) }
        def latest_release_for_unpinned_sha(source_checker, finder)
          return if source_checker.local_tag_for_pinned_sha

          latest = finder.latest_release_version
          latest if latest.is_a?(String)
        end

        sig do
          params(
            source_checker: Dependabot::GitCommitChecker,
            finder: LatestVersionFinder,
            classification: RefClassifier,
            latest_tag: Dependabot::GitTagDetails,
            latest: String
          ).returns(T.nilable(String))
        end
        def latest_commit_for_unpinned_sha(source_checker, finder, classification, latest_tag, latest)
          selected_tag = latest_date_tag_for_unpinned_sha(
            source_checker,
            finder,
            latest_tag,
            classification: classification
          )
          return latest_date_tag_commit(source_checker, selected_tag) if selected_tag
          return if version_comparator.downgrade_commit?(
            latest,
            latest_tag.tag,
            source_checker,
            classification: classification
          )

          latest
        end

        sig do
          params(
            source_checker: Dependabot::GitCommitChecker,
            finder: LatestVersionFinder,
            classification: RefClassifier,
            fallback: T.proc.returns(T.nilable(String))
          ).returns(T.nilable(String))
        end
        def latest_commit_for_pinned_sha(source_checker, finder, classification, fallback)
          new_tag = finder.latest_version_tag_respecting_cooldown
          return if finder.version_without_release_tag?(new_tag)
          return if new_tag && version_comparator.downgrade?(
            new_tag,
            nil,
            source_checker,
            classification: classification
          )
          return new_tag&.commit_sha if tag_resolvable_sha?(
            source_checker,
            new_tag,
            classification: classification
          )

          fallback.call
        end
      end
    end
  end
end
