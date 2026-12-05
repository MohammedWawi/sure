# A person's net zakatable wealth on every day of their history, in their
# calculation currency, read from Sure's daily balances (BR11): nothing is
# entered twice and nothing is stored.
#
# - Only the accounts on their board that count are added up (BR13, BR17,
#   BR18), each at its weight: their equal part of a shared account (BR14),
#   times the counted percentage of an asset, or minus a deducted liability
#   (BR19).
# - Each day's balance is converted at that day's rate (BR15, BR16). A day on
#   which a counted account has a balance but no rate is unknown, not zero
#   (BR22), and so is any day before the first balance of the account the
#   history starts from; both are disclosed.
# - A transfer between two of their counted accounts whose two sides are
#   dated apart leaves the money in neither account for a few days. Those
#   days count it where it left from, so moving money between their own
#   accounts never changes their wealth (BR20); any fee is still lost.
class Zakat::WealthSeries
  Line = Data.define(:account_id, :name, :liability, :balance, :currency, :owners, :percent, :counted, :amount)
  Disclosure = Data.define(:kind, :account_id, :account_name, :date)

  attr_reader :board, :currency, :to

  def initialize(board:, currency:, to:)
    @board = board
    @currency = currency
    @to = to
  end

  def first_date
    counted.filter_map { |entry| balances_by_account[entry.account.id]&.first&.first }.min
  end

  def dates
    first_date ? (first_date..to).to_a : []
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
      row = balances_by_account[entry.account.id]&.reverse&.find { |(date, _, _)| date <= to }
      balance, balance_currency = row ? row[1..2] : [ nil, entry.account.currency ]
      rate = balance && rates.rate(balance_currency, to)

      Line.new(
        account_id: entry.account.id, name: entry.account.name, liability: entry.liability?,
        balance: balance, currency: balance_currency, owners: entry.owners, percent: entry.percent,
        counted: entry.counted, amount: rate && entry.counted ? (balance * rate * entry.weight).round(4) : nil
      )
    end
  end

  private
    def counted
      @counted ||= board.counted.reject { |entry| entry.weight.zero? }
    end

    def balances_by_account
      @balances_by_account ||= Balance.where(account_id: board.entries.map { |entry| entry.account.id }, date: ..to)
        .order(:date).pluck(:account_id, :date, :balance, :currency)
        .group_by(&:first).transform_values { |rows| rows.map { |row| row[1..] } }
    end

    def rates
      @rates ||= Zakat::RateTable.new(
        from: balances_by_account.values.flatten(1).map(&:last) + board.entries.map { |entry| entry.account.currency },
        to: currency, through: to
      )
    end

    def walk
      @disclosures = {}
      return {} if first_date.nil?

      positions = Hash.new(-1)
      adjustments = in_transit_adjustments

      dates.index_with do |date|
        total = BigDecimal("0")
        known = true

        counted.each do |entry|
          rows = balances_by_account[entry.account.id] || []
          position = positions[entry.account.id]
          position += 1 while position + 1 < rows.size && rows[position + 1].first <= date
          positions[entry.account.id] = position

          # Before its first balance an account counts as empty. That is only
          # a gap when it opens with money already in it.
          if position.negative?
            disclose(:history_starts_later, entry, rows.first.first) if rows.any? && !rows.first[1].zero?
            next
          end

          _, balance, balance_currency = rows[position]
          rate = rates.rate(balance_currency, date)
          if rate.nil?
            disclose(:missing_exchange_rate, entry, date)
            known = false
            next
          end

          total += balance * rate * entry.weight
        end

        known ? (total + adjustments.fetch(date, 0)).round(4) : nil
      end
    end

    # { date => amount } to add back while a transfer between two counted
    # accounts is on its way.
    def in_transit_adjustments
      weights = counted.to_h { |entry| [ entry.account.id, entry.weight ] }
      adjustments = Hash.new(BigDecimal("0"))

      transfers_between(weights.keys).each do |transfer|
        out_entry = transfer.outflow_transaction.entry
        in_entry = transfer.inflow_transaction.entry
        next if out_entry.date == in_entry.date

        # The side that moved first is the one whose money is missing.
        first = out_entry.date < in_entry.date ? out_entry : in_entry
        later = first == out_entry ? in_entry : out_entry
        rate = rates.rate(first.currency, first.date)
        next if rate.nil?

        sign = first == out_entry ? 1 : -1
        amount = first.amount.abs * rate * weights.fetch(first.account_id) * sign
        (first.date...later.date).each { |date| adjustments[date] += amount }
      end

      adjustments
    end

    def transfers_between(account_ids)
      transaction_ids = Entry.where(account_id: account_ids, entryable_type: "Transaction").select(:entryable_id)

      Transfer.where(outflow_transaction_id: transaction_ids, inflow_transaction_id: transaction_ids)
        .includes(outflow_transaction: :entry, inflow_transaction: :entry)
        .select { |transfer| account_ids.include?(transfer.outflow_transaction.entry.account_id) && account_ids.include?(transfer.inflow_transaction.entry.account_id) }
    end

    def disclose(kind, entry, date)
      @disclosures[[ kind, entry.account.id ]] ||= Disclosure.new(kind: kind, account_id: entry.account.id, account_name: entry.account.name, date: date)
    end
end
