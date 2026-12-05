module ZakatHelper
  PERCENT_TREATMENTS = %i[investment_partial retirement_accessible].freeze

  def zakat_treatment_label(treatment)
    t("zakat.treatments.#{treatment}")
  end

  # "Automatic" first, labelled with the treatment it currently resolves to,
  # then every treatment allowed for this side of the balance sheet.
  def zakat_treatment_options(account)
    allowed = account.liability ? ZakatAccountSetting::DEBT_TREATMENTS : ZakatAccountSetting::ASSET_TREATMENTS
    automatic = [ t("zakat.accounts.automatic", treatment: zakat_treatment_label(account.default_treatment)), "auto" ]

    [ automatic, *(allowed + [ "exempt" ]).map { |treatment| [ zakat_treatment_label(treatment), treatment ] } ]
  end

  def zakat_selected_treatment(account)
    account.source == :user ? account.treatment.to_s : "auto"
  end

  # The current treatment as text, for a viewer who may not change it.
  def zakat_treatment_text(account)
    if account.source == :user
      zakat_treatment_label(account.treatment)
    else
      t("zakat.accounts.automatic", treatment: zakat_treatment_label(account.default_treatment))
    end
  end

  def zakat_percent_editable?(account)
    PERCENT_TREATMENTS.include?(account.treatment)
  end

  # What share of the account counts, as the table shows it.
  def zakat_counted_share(account)
    case account.kind
    when :debt then t("zakat.accounts.debt_rule")
    when :exempt then t("zakat.accounts.not_counted")
    else number_to_percentage(account.percent, precision: 0)
    end
  end

  # The rule's ID, linking to its section of the in-app rules page.
  def zakat_rule_pill(rule_key)
    link_to rules_zakat_path(anchor: Zakat::Rules.rule(rule_key)[:anchor]),
            title: t("zakat.rules.pill_title", id: Zakat::Rules.rule_id(rule_key)), class: "inline-flex" do
      render DS::Pill.new(label: Zakat::Rules.rule_id(rule_key), tone: :gray)
    end
  end

  def zakat_line_amount(line)
    line.asset? ? format_money(line.amount) : format_money(-line.amount)
  end

  def zakat_line_note(line)
    line.note ? t("zakat.calculation.notes.#{line.note}") : nil
  end

  def zakat_metal_label(metal)
    t("zakat.terms.#{metal}")
  end

  def zakat_warning_message(warning)
    t("zakat.warnings.#{warning.kind}", account: warning.account_name, date: warning.date && format_date(warning.date))
  end

  # Net wealth and nisab at each month-end, for the multi-series chart.
  def zakat_months_chart_data(months, currency)
    {
      granularity: "month",
      currency: currency,
      series: [
        { name: t("zakat.months.net"), color: "var(--color-success)", values: zakat_chart_points(months, &:net) },
        { name: t("zakat.months.nisab"), color: "var(--color-warning)", values: zakat_chart_points(months, &:nisab) }
      ]
    }
  end

  private
    def zakat_chart_points(months)
      months.map do |month|
        amount = yield(month)
        { date: month.date.iso8601, label: format_date(month.date), short_label: l(month.date, format: "%b"), value: amount&.amount.to_f }
      end
    end
end
