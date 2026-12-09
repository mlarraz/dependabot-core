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
          source_checker: Dependabot::GitCommitChecker
        ).returns([T::Boolean, T.nilable(String)])
      end
      def security_update_ref(finder:, source:, current_ref:, source_checker:)
        lowest_fix = finder.lowest_security_fix_release
        return [false, nil] unless lowest_fix

        current_version = current_security_version(
          current_ref: current_ref,
          release_tag: lowest_fix.details.tag,
          source_checker: source_checker
        )
        if current_version && source
          return security_update_for_version(current_version, source, current_ref, source_checker)
        end
        return security_update_for_date_ref(source, current_ref, source_checker) if date_tag_ref?(source, current_ref)

        [true, ref_for_release(lowest_fix.details, current_ref: current_ref, source_checker: source_checker)]
      end

      sig do
        params(
          current_ref: T.nilable(String),
          release_tag: String,
          source_checker: Dependabot::GitCommitChecker
        ).returns(T.nilable(Gem::Version))
      end
      def current_security_version(current_ref:, release_tag:, source_checker:)
        return unless current_ref

        version_comparator.version_for_current_ref(current_ref, release_tag, source_checker)
      end

      sig do
        params(
          current_version: Gem::Version,
          source: GitSource,
          current_ref: T.nilable(String),
          source_checker: Dependabot::GitCommitChecker
        ).returns([T::Boolean, T.nilable(String)])
      end
      def security_update_for_version(current_version, source, current_ref, source_checker)
        version = version_class.new(current_version.to_s)
        return [true, nil] unless security_advisories.any? { |advisory| advisory.vulnerable?(version) }

        source_ref = if current_ref && version_class.correct?(current_ref)
                       current_ref
                     else
                       version.to_s
                     end
        source_finder = latest_version_finder_for(
          source,
          ref: source_ref,
          minimum_version: version_class.new(current_version.to_s)
        )
        new_tag = source_finder.lowest_security_fix_release
        return [true, nil] unless new_tag

        [
          true,
          ref_for_release(new_tag.details, current_ref: current_ref, source_checker: source_checker)
        ]
      end

      sig do
        params(
          source: T.nilable(GitSource),
          current_ref: T.nilable(String)
        ).returns(T::Boolean)
      end
      def date_tag_ref?(source, current_ref)
        return false unless source && current_ref

        version_comparator.date_tag?(current_ref)
      end

      sig do
        params(
          source: T.nilable(GitSource),
          current_ref: T.nilable(String),
          source_checker: Dependabot::GitCommitChecker
        ).returns([T::Boolean, T.nilable(String)])
      end
      def security_update_for_date_ref(source, current_ref, source_checker)
        source_finder = latest_version_finder_for(T.must(source), ref: T.must(current_ref))
        source_fix = source_finder.lowest_security_fix_release
        return [true, nil] unless source_fix

        [
          true,
          ref_for_release(source_fix.details, current_ref: current_ref, source_checker: source_checker)
        ]
      end
    end
  end
end
