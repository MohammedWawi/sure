# Coordinates one evaluation. Provider calls and the daily walk finish
# before the result and its hawls are published together.
class Zakat::Evaluator
  def initialize(user, as_of: user.family.local_date)
    @user = user
    @as_of = as_of
  end

  def evaluate!(import: false)
    started_at = Time.current
    setting = @user.zakat_setting!
    currency = setting.calculation_currency
    board = Zakat::AccountBoard.new(@user, setting: setting)
    wealth = Zakat::WealthSeries.new(board: board, currency: currency, from: setting.hawl_start_on, to: @as_of)
    used_previous_close = import && Time.use_zone(@user.family.resolved_time_zone) do
      Zakat::MarketData.new(wealth: wealth, metal: setting.nisab_metal).import!
    end

    nisab = Zakat::NisabSeries.new(metal: setting.nisab_metal, grams: setting.nisab_grams, currency: currency,
                                   from: wealth.first_date || @as_of, to: @as_of, used_previous_close: used_previous_close)
    calculation = Zakat::Calculation.new(setting: setting, wealth: wealth, nisab: nisab)
    ZakatEvaluation.replace_for!(@user, attributes: calculation.attributes.merge(evaluated_at: started_at), hawls: calculation.hawls)
  end
end
