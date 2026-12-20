# A person's net zakatable wealth on every day of their history, in their
# calculation currency, read from Sure's daily balances (BR11): nothing is
# entered twice and nothing is stored.
#
# - Only the accounts on their board that count are added up (BR13, BR17,
#   BR18), each at its weight: their equal part of a shared account (BR14),
#   times the counted percentage of an asset, or minus a deducted liability
#   (BR19).
# - Each day's balance is converted at that day's rate (BR15, BR16). A day on
#   which a counted balance or transfer has no rate is unknown (BR22).
#   An account contributes from its first balance. Missing histories are
#   disclosed separately, so they do not mask other accounts' balances.
# - A transfer between two of their counted accounts whose two sides are
#   dated apart leaves the money in neither account for a few days. Those
#   days count it where it left from, so moving money between their own
#   accounts never changes their wealth (BR20); any fee is still lost.
class Zakat::WealthSeries
  Line = Data.define(:account_id, :name, :liability, :balance, :currency, :owners, :percent, :counted, :amount)
  Disclosure = Data.define(:kind, :account_id, :account_name, :date)

  attr_reader :board, :currency, :from, :to

  def initialize(board:, currency:, to:, from: nil)
    @board = board
    @currency = currency
    @from = from
    @to = to
  end

  # Bound the walk, not the balance query. The last balance before the
  # chosen date and any transfers already in transit still count that day.
  def first_date
    @first_date ||= begin
      earliest = counted.filter_map { |entry| balances_by_account[entry.account.id]&.first&.first }.min
      [ earliest, from ].compact.max if earliest && (!from || from <= to)
    end
  end

  def counted_accounts?
    counted.any?
  end

  # Use the same set for importing provider data and looking up daily rates.
  def currencies
    @currencies ||= begin
      held = counted.flat_map { |entry| balances_by_account.fetch(entry.account.id, []).map(&:last) }
      held | transfers.map { |first, _| first.currency }
    end
  end

  def dates
    @dates ||= first_date ? (first_date..to).to_a : []
  end

  # { date => BigDecimal or nil }
  def net
    @net ||= walk
  end

  def disclosures
    net
    @disclosures.values
  end

  # How each of the person's accounts stands on the last day.
  def lines
    @lines ||= board.entries.map do |entry|
      row = balances_by_account[entry.account.id]&.last
      balance, balance_currency = row ? row[1..2] : [ nil, entry.account.currency ]

      Line.new(
        account_id: entry.account.id, name: entry.account.name, liability: entry.liability?,
        balance: balance, currency: balance_currency, owners: entry.owners, percent: entry.percent,
        counted: entry.counted, amount: contribution(entry, balance, balance_currency)
      )
    end
  end

  private
    def contribution(entry, balance, balance_currency)
      return unless entry.counted
      return BigDecimal("0") if entry.weight.zero?

      rate = balance && rates.rate(balance_currency, to)
      (balance * rate * entry.weight).round(4) if rate
    end

    def counted
      @counted ||= board.counted.reject { |entry| entry.weight.zero? }
    end

    def balances_by_account
      @balances_by_account ||= Balance.where(account_id: board.entries.map { |entry| entry.account.id }, date: ..to)
        .order(:date).pluck(:account_id, :date, :balance, :currency)
        .group_by(&:first).transform_values { |rows| rows.map { |row| row[1..] } }
    end

    def rates
      @rates ||= Zakat::RateTable.new(from: currencies, to: currency, through: to)
    end

    def walk
      @disclosures = {}
      counted.each do |entry|
        opening = balances_by_account[entry.account.id]&.first
        if opening.nil?
          disclose(:history_starts_later, entry, nil)
        elsif first_date && opening.first > first_date && !opening[1].zero?
          disclose(:history_starts_later, entry, opening.first)
        end
      end
      return {} if first_date.nil?

      positions = Hash.new(-1)
      adjustments = in_transit_adjustments

      dates.index_with do |date|
        total = BigDecimal("0")
        known = !adjustments[date].nil?

        counted.each do |entry|
          rows = balances_by_account[entry.account.id] || []
          position = positions[entry.account.id]
          position += 1 while position + 1 < rows.size && rows[position + 1].first <= date
          positions[entry.account.id] = position

          next if position.negative?

          _, balance, balance_currency = rows[position]
          rate = rates.rate(balance_currency, date)
          if rate.nil?
            disclose(:missing_exchange_rate, entry, date)
            known = false
            next
          end

          total += balance * rate * entry.weight
        end

        known ? (total + adjustments[date]).round(4) : nil
      end
    end

    # Entry amounts already use the same inflow/outflow signs for cash and
    # debt. A credit to a card reduces debt, so subtract it until settlement.
    # A missing rate makes that day unknown even when other transfers have rates.
    def in_transit_adjustments
      entries = counted.index_by { |entry| entry.account.id }
      adjustments = Hash.new(BigDecimal("0"))

      transfers.each do |first, later|
        entry = entries.fetch(first.account_id)
        amount = first.amount * entry.weight.abs
        start = [ first.date, first_date ].max
        finish = [ later.date, to + 1 ].min
        (start...finish).each do |date|
          rate = rates.rate(first.currency, date)
          if rate.nil?
            disclose(:missing_exchange_rate, entry, date)
            adjustments[date] = nil
          elsif adjustments[date]
            adjustments[date] += amount * rate
          end
        end
      end

      adjustments
    end

    def transfers
      return [] unless first_date

      @transfers ||= begin
        ids = counted.map { |entry| entry.account.id }
        transactions = Entry.where(account_id: ids, entryable_type: "Transaction").select(:entryable_id)
        Transfer.confirmed.where(outflow_transaction_id: transactions, inflow_transaction_id: transactions)
          .includes(outflow_transaction: :entry, inflow_transaction: :entry).filter_map do |transfer|
            first, later = [ transfer.outflow_transaction.entry, transfer.inflow_transaction.entry ].sort_by(&:date)
            next if first.date == later.date || first.date > to || later.date <= first_date

            [ first, later ]
          end
      end
    end

    def disclose(kind, entry, date)
      key = [ kind, entry.account.id ]
      previous = @disclosures[key]
      return if previous && (previous.date.nil? || previous.date <= date)

      @disclosures[key] = Disclosure.new(kind: kind, account_id: entry.account.id, account_name: entry.account.name, date: date)
    end
end
