module ZakatHelper
  def zakat_date(date)
    tag.time(format_date(date), datetime: date.iso8601)
  end

  def zakat_hawl_date(date)
    year, month, day = Zakat::HijriCalendar.parts(date)
    hijri = t("zakat.current.hijri_date", day: day, month: t("zakat.current.hijri_months").fetch(month - 1), year: year)
    safe_join([ zakat_date(date), tag.span("· #{hijri}", class: "inline-block text-secondary") ], " ")
  end

  def zakat_rate(rate)
    number_to_percentage(rate * 100, precision: 3, strip_insignificant_zeros: true)
  end

  def zakat_money(amount, currency, unknown: t("zakat.summary.unknown"))
    return unknown if amount.blank?

    format_money(Money.new(amount.to_d, currency))
  end

  def zakat_basis_label(evaluation, key)
    value = evaluation.setting(key)
    if key == :year_type && value == "lunar" && evaluation.setting(:lunar_calendar).blank?
      return t("zakat.basis.fixed_lunar_year")
    end

    t("settings.zakat.show.#{key}.#{value}")
  end

  def zakat_percentage(percent)
    number_to_percentage(percent.to_d, precision: 2, strip_insignificant_zeros: true)
  end

  def zakat_net_balance_label(lines)
    known = lines.count { |line| line["balance"].present? }
    return t("zakat.accounts.known_net_balance", known: known, total: lines.size) if known < lines.size

    t("zakat.accounts.net_balance", count: lines.size)
  end

  def zakat_net_balances(evaluation)
    totals = evaluation.net_balances_by_currency
    return t("zakat.summary.unknown") if totals.empty?

    safe_join(totals.map do |currency, amount|
      value = zakat_money(amount, currency)
      if totals.size > 1 || currency != evaluation.currency
        value = t("zakat.accounts.currency_total", amount: value, currency: currency)
      end
      tag.span(value, class: "block")
    end)
  end

  def zakat_month_rows(months)
    peak = months.filter_map { |month| month["zakat"]&.to_d }.max.to_d
    months.map do |month|
      amount = month["zakat"]&.to_d
      height = peak.positive? && amount ? (amount / peak * 100).round(1) : 0
      month.merge("month" => Date.iso8601(month.fetch("month")), "height" => height)
    end
  end

  def zakat_disclosure_message(disclosure)
    if disclosure["kind"] == "missing_start_history"
      return t("zakat.disclosures.missing_start_history", date: format_date(Date.iso8601(disclosure.fetch("date"))))
    end

    name = disclosure.fetch("account_name")
    name = t("zakat.metals.#{name}").capitalize if disclosure["account_id"].blank?
    key = "zakat.disclosures.#{disclosure.fetch("kind")}"
    date = disclosure["date"].presence

    date ? t(key, name: name, date: format_date(Date.iso8601(date))) : t("#{key}_none", name: name)
  end
end
