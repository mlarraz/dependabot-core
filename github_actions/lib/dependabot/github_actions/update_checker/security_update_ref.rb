# typed: strong
# frozen_string_literal: true

require "dependabot/github_actions/update_checker"

module Dependabot
  module GithubActions
    class UpdateChecker < Dependabot::UpdateCheckers::Base
      extend T::Sig

      private

      sig do
        params(
          finder: LatestVersionFinder,
          source: T.nilable(GitSource),
          current_ref: T.nilable(String),
          source_checker: Dependabot::GitCommitChecker,
          ref_classifier: RefClassifier
        ).returns([T::Boolean, T.nilable(String)])
      end
      def security_update_ref(finder:, source:, current_ref:, source_checker:, ref_classifier:)
        lowest_fix = finder.lowest_security_fix_release
        return [false, nil] unless lowest_fix

        current_version = current_security_version(
          current_ref: current_ref,
          release_tag: lowest_fix.details.tag,
          source_checker: source_checker,
          ref_classifier: ref_classifier
        )
        if current_version && source
          return security_update_for_version(
            current_version,
            source,
            lowest_fix.details.tag,
            source_checker,
            ref_classifier
          )
        end
        if source
          date_ref = security_date_ref(current_ref, lowest_fix.details.tag, source_checker, ref_classifier)
          return security_update_for_date_ref(source, current_ref, date_ref, source_checker, ref_classifier) if
            date_ref
        end

        [
          true,
          ref_for_release(
            lowest_fix.details,
            current_ref: current_ref,
            source_checker: source_checker,
            ref_classifier: ref_classifier
          )
        ]
      end

      sig do
        params(
          current_ref: T.nilable(String),
          release_tag: String,
          source_checker: Dependabot::GitCommitChecker,
          ref_classifier: RefClassifier
        ).returns(T.nilable(String))
      end
      def security_date_ref(current_ref, release_tag, source_checker, ref_classifier)
        return unless current_ref && (ref_classifier.date_tag? || ref_classifier.sha?)

        version_comparator.date_tag_for_current_ref(
          current_ref,
          release_tag,
          source_checker,
          classification: ref_classifier
        )
      end

      sig do
        params(
          current_ref: T.nilable(String),
          release_tag: String,
          source_checker: Dependabot::GitCommitChecker,
          ref_classifier: RefClassifier
        ).returns(T.nilable(Gem::Version))
      end
      def current_security_version(current_ref:, release_tag:, source_checker:, ref_classifier:)
        return unless current_ref

        version_comparator.version_for_current_ref(
          current_ref,
          release_tag,
          source_checker,
          classification: ref_classifier
        )
      end

      sig do
        params(
          current_version: Gem::Version,
          source: GitSource,
          release_tag: String,
          source_checker: Dependabot::GitCommitChecker,
          ref_classifier: RefClassifier
        ).returns([T::Boolean, T.nilable(String)])
      end
      def security_update_for_version(current_version, source, release_tag, source_checker, ref_classifier)
        current_ref = source[:ref]
        version = version_class.new(current_version.to_s)
        return [true, nil] unless security_advisories.any? { |advisory| advisory.vulnerable?(version) }

        source_ref = security_finder_ref(current_version, current_ref, release_tag, ref_classifier)
        finder_source = security_finder_source(source, current_ref, source_ref)
        finder_ref = if version_class.correct?(source_ref)
                       source_ref
                     else
                       current_version.to_s
                     end
        source_finder = latest_version_finder_for(
          finder_source,
          ref: finder_ref,
          minimum_version: version_class.new(current_version.to_s)
        )
        new_tag = source_finder.lowest_security_fix_release
        return [true, nil] unless new_tag

        [
          true,
          ref_for_release(
            new_tag.details,
            current_ref: current_ref,
            source_checker: source_checker,
            ref_classifier: ref_classifier
          )
        ]
      end

      sig do
        params(
          current_version: Gem::Version,
          current_ref: T.nilable(String),
          release_tag: String,
          ref_classifier: RefClassifier
        ).returns(String)
      end
      def security_finder_ref(current_version, current_ref, release_tag, ref_classifier)
        return current_ref if current_ref && !ref_classifier.sha?

        if current_ref && ref_classifier.sha?
          version_comparator.version_tag_for_current_ref(current_ref, release_tag, current_version) ||
            current_version.to_s
        else
          current_version.to_s
        end
      end

      sig do
        params(source: GitSource, current_ref: T.nilable(String), source_ref: String)
          .returns(GitSource)
      end
      def security_finder_source(source, current_ref, source_ref)
        return source if source_ref == current_ref

        source.merge(ref: source_ref)
      end

      sig do
        params(
          source: GitSource,
          current_ref: T.nilable(String),
          date_ref: T.nilable(String),
          source_checker: Dependabot::GitCommitChecker,
          ref_classifier: RefClassifier
        ).returns([T::Boolean, T.nilable(String)])
      end
      def security_update_for_date_ref(source, current_ref, date_ref, source_checker, ref_classifier)
        return [true, nil] unless date_ref

        date_version = RefClassifier.date_tag_version(date_ref)
        return [true, nil] unless date_version
        return [true, nil] unless security_advisories.any? do |advisory|
          advisory.vulnerable?(version_class.new(date_version))
        end

        finder_source = if ref_classifier.sha?
                          source.merge(ref: date_ref)
                        else
                          source
                        end
        source_finder = latest_version_finder_for(finder_source, ref: date_version)
        source_fix = source_finder.lowest_security_fix_release
        return [true, nil] unless source_fix

        [
          true,
          ref_for_release(
            source_fix.details,
            current_ref: current_ref,
            source_checker: source_checker,
            ref_classifier: ref_classifier
          )
        ]
      end
    end
  end
end
