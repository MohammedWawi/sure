module Family::ZakatAssessable
  extend ActiveSupport::Concern

  # The family's Zakat on `as_of` for one viewer: with their choices of year,
  # hawl method and nisab metal (User#zakat_options), and over the accounts
  # they may see (User#accessible_accounts), as the rest of Sure shows them.
  # Without a user it covers every account with the default choices.
  #
  # With `fetch_prices`, a missing metal price is fetched from the exchange
  # rate provider and saved before the result is worked out again
  # (Zakat::MetalPriceFetcher). See Zakat::Assessment.
  def zakat_assessment(as_of: Date.current, user: Current.user, fetch_prices: false)
    options = user ? user.zakat_options : Zakat::Rules::DEFAULT_OPTIONS
    scope = user ? user.accessible_accounts : accounts
    assess = -> { cached_zakat_assessment(as_of, options, scope) }

    result = assess.call
    return result unless fetch_prices

    Zakat::MetalPriceFetcher.new(self, metal: options[:nisab_metal]).complete(result, &assess)
  end

  # Changes when a sync finishes (new or changed entries, imports, rates),
  # when any Zakat input changes (the profile, an account's treatment, a metal
  # price or a payment) and when the accounts in view change (a new account,
  # a share granted or withdrawn).
  def zakat_assessment_cache_key(as_of, options, scope = accounts)
    choices = options.values_at(*Zakat::Rules::OPTIONS.keys).join("-")
    build_cache_key("zakat/#{as_of.iso8601}/#{choices}/#{zakat_inputs_version}/#{zakat_accounts_version(scope)}", invalidate_on_data_updates: true)
  end

  private
    def cached_zakat_assessment(as_of, options, scope)
      Rails.cache.fetch(zakat_assessment_cache_key(as_of, options, scope)) do
        Zakat::Assessment.new(self, as_of: as_of, accounts: scope, **options).result
      end
    end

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

    def zakat_accounts_version(scope)
      Digest::SHA256.hexdigest(scope.pluck(:id).sort.join(","))[0, 16]
    end
end
