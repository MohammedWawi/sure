module ZakatHelper
  def zakat_start_label(evaluation)
    date = evaluation.hawl_start_on
    return t("zakat.summary.start.automatic") unless date

    t("zakat.summary.start.manual", date: format_date(date))
  end

  def zakat_money(amount, currency, unknown: t("zakat.summary.unknown"))
    return unknown if amount.blank?

    format_money(Money.new(amount.to_d, currency))
  end

  def zakat_percentage(percent)
    number_to_percentage(percent.to_d, precision: 2, strip_insignificant_zeros: true)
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
