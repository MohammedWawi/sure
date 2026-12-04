module Family::ZakatAssessable
  extend ActiveSupport::Concern

  # The family's Zakat on `as_of` with one user's choices of year, hawl method
  # and nisab metal (User#zakat_options). See Zakat::Assessment.
  def zakat_assessment(as_of: Date.current, user: Current.user)
    options = user ? user.zakat_options : Zakat::Rules::DEFAULT_OPTIONS

    Rails.cache.fetch(zakat_assessment_cache_key(as_of, options)) do
      Zakat::Assessment.new(self, as_of: as_of, **options).result
    end
  end

  # Changes when a sync finishes (new or changed entries, imports, rates) and
  # when any Zakat input changes: the profile, an account's treatment, a metal
  # price or a payment.
  def zakat_assessment_cache_key(as_of, options)
    choices = options.values_at(*Zakat::Rules::OPTIONS.keys).join("-")
    build_cache_key("zakat/#{as_of.iso8601}/#{choices}/#{zakat_inputs_version}", invalidate_on_data_updates: true)
  end

  private
    def zakat_inputs_version
      versions = [
        ZakatProfile.where(family_id: id),
        ZakatAccountSetting.joins(:account).where(accounts: { family_id: id }),
        zakat_metal_prices,
        zakat_payments
      ].map do |scope|
        count, max_at = scope.pick(Arel.sql("count(*)"), Arel.sql("max(#{scope.klass.quoted_table_name}.updated_at)"))
        "#{count}.#{max_at&.to_f}"
      end

      Digest::SHA256.hexdigest(versions.join("|"))[0, 16]
    end
end
