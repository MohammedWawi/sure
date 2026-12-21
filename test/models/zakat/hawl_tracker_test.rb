require "test_helper"

class Zakat::HawlTrackerTest < ActiveSupport::TestCase
  START = Date.new(2025, 1, 1)
  NISAB = 1_000

  test "a hawl starts on the first day wealth reaches nisab and completes a lunar year later" do
    hawls = track({ START => 500, START + 10 => 1_000 }, through: START + 10 + 354)

    first = hawls.first
    assert_equal START + 10, first.started_on
    assert_equal START + 10 + 354, first.ends_on
    assert_equal :completed, first.status
    assert_equal BigDecimal("25"), first.zakat_amount, "2.5% of the 1,000 held at completion"
  end

  test "a solar year lasts one calendar year and uses the 2.577% rate" do
    hawls = track({ START => 1_000 }, through: START + 1.year, year_type: :solar)

    assert_equal START + 1.year, hawls.first.ends_on
    assert_equal :completed, hawls.first.status
    assert_equal BigDecimal("25.77"), hawls.first.zakat_amount
  end

  test "under the continuous method one day below nisab breaks the hawl and the next one starts when wealth recovers" do
    hawls = track({ START => 1_000, START + 100 => 999, START + 101 => 1_200 }, through: START + 200)

    broken, running = hawls
    assert_equal :broken, broken.status
    assert_equal START + 100, broken.stopped_on
    assert_equal :below_nisab, broken.stop_reason
    assert_equal BigDecimal("999"), broken.stop_wealth
    assert_equal BigDecimal(NISAB), broken.stop_nisab

    assert_equal :running, running.status
    assert_equal START + 101, running.started_on
  end

  test "under the start and end method a dip in the middle does not break the hawl" do
    hawls = track({ START => 1_000, START + 100 => 10, START + 300 => 1_500 }, through: START + 354, hawl_method: :start_end)

    assert_equal [ :completed ], hawls.first(1).map(&:status)
    assert_equal BigDecimal("37.5"), hawls.first.zakat_amount
  end

  test "under the start and end method losing everything breaks the hawl" do
    hawls = track({ START => 1_000, START + 100 => 0, START + 300 => 1_500 }, through: START + 354, hawl_method: :start_end)

    assert_equal :broken, hawls.first.status
    assert_equal :wealth_gone, hawls.first.stop_reason
  end

  test "under the start and end method being below nisab on the last day breaks the hawl" do
    hawls = track({ START => 1_000, START + 354 => 900 }, through: START + 354, hawl_method: :start_end)

    assert_equal :broken, hawls.first.status
    assert_equal :below_nisab_at_end, hawls.first.stop_reason
  end

  test "a change in nisab alone can break a hawl and start one, with no change in wealth" do
    nisab = { START => 1_000, START + 50 => 1_100, START + 80 => 1_040 }
    hawls = track({ START => 1_050 }, through: START + 100, nisab: nisab)

    assert_equal :broken, hawls.first.status
    assert_equal START + 50, hawls.first.stopped_on
    assert_equal START + 80, hawls.second.started_on
  end

  test "a hawl completes on its date with no transaction that day, and the next one starts then" do
    hawls = track({ START => 2_000 }, through: START + 400)

    assert_equal %i[completed running], hawls.map(&:status)
    assert_equal START + 354, hawls.second.started_on
  end

  test "zakat on the minimum takes the lowest wealth held during the hawl" do
    wealth = { START => 1_500, START + 30 => 1_100, START + 60 => 3_000 }

    end_value = track(wealth, through: START + 354).first
    minimum = track(wealth, through: START + 354, zakat_base: :minimum).first

    assert_equal BigDecimal("75"), end_value.zakat_amount
    assert_equal BigDecimal("27.5"), minimum.zakat_amount
    assert_equal START + 30, minimum.minimum_on
  end

  test "a day without wealth or nisab data stops the running hawl instead of counting as zero" do
    hawls = track({ START => 1_500 }, through: START + 100, nisab: { START => 1_000 }, unknown_nisab_on: [ START + 40 ])

    assert_equal :broken, hawls.first.status
    assert_equal :missing_data, hawls.first.stop_reason
    assert_equal START + 40, hawls.first.stopped_on
  end

  test "a running hawl projects zakat on what is held now" do
    hawl = track({ START => 1_000, START + 20 => 4_000 }, through: START + 30).sole

    assert_equal :running, hawl.status
    assert_equal BigDecimal("100"), hawl.zakat_amount
    assert_equal BigDecimal("4000"), hawl.latest_wealth
  end

  test "the completion day uses the ending hawl's minimum, then resets, and a gap stays unknown" do
    due = START + 354
    dates = (START..due + 2).to_a
    wealth = carry({ START => 1_000, START + 1 => 2_000 }, dates)
    wealth[due + 2] = nil
    tracker = Zakat::HawlTracker.new(dates: dates, wealth: wealth, nisab: dates.index_with(NISAB),
                                     zakat_base: :minimum, estimate_on: [ due, due + 1, due + 2 ])

    assert_equal({ due => 25, due + 1 => 50, due + 2 => nil }, tracker.estimates)
    assert_equal tracker.hawls.first.zakat_amount, tracker.estimates[due]
  end

  test "both methods check the 355th day before recording a completed leap-year hawl" do
    start = Date.new(2025, 6, 27)
    due = Date.new(2026, 6, 17)
    dates = (start..due).to_a

    Zakat::HawlTracker::METHODS.each do |method|
      options = { dates: dates, nisab: dates.index_with(NISAB), hawl_method: method }
      wealth = dates.index_with(1_200)
      completed, following = Zakat::HawlTracker.new(**options, wealth: wealth).hawls
      assert_equal :completed, completed.status
      assert_equal due, completed.ends_on
      assert_equal due, following.started_on
      assert_equal Date.new(2027, 6, 6), following.ends_on

      wealth[due] = 950
      broken = Zakat::HawlTracker.new(**options, wealth: wealth).hawls.sole
      assert_equal :broken, broken.status
      assert_equal due, broken.stopped_on
    end
  end

  test "both solar methods keep the Gregorian leap-day anniversary and solar rate" do
    start = Date.new(2024, 2, 29)
    due = Date.new(2025, 2, 28)
    dates = (start..due).to_a
    Zakat::HawlTracker::METHODS.each do |method|
      tracker = Zakat::HawlTracker.new(dates: dates, wealth: dates.index_with(1_000), nisab: dates.index_with(NISAB),
                                       year_type: :solar, hawl_method: method)
      assert_equal due, tracker.hawls.first.ends_on
      assert_equal :completed, tracker.hawls.first.status
      assert_equal BigDecimal("25.77"), tracker.hawls.first.zakat_amount
    end
  end

  test "start and end checks keep a known low during a nisab gap without estimating that day" do
    due = Zakat.hawl_end(START, :lunar)
    dates = (START..due).to_a
    gap = due - 1
    tracker = Zakat::HawlTracker.new(dates: dates, wealth: dates.index_with(2_000).merge(gap => 500),
      nisab: dates.index_with(NISAB).merge(gap => nil), hawl_method: :start_end,
      zakat_base: :minimum, estimate_on: [ gap, due ])

    assert_equal %i[completed running], tracker.hawls.map(&:status)
    assert_equal gap, tracker.hawls.first.minimum_on
    assert_equal({ gap => nil, due => 12.5 }, tracker.estimates)
  end

  test "start and end checks still require both endpoints and positive wealth between them" do
    due = Zakat.hawl_end(START, :lunar)
    options = { through: due, hawl_method: :start_end }
    assert_equal START + 1, track({ START => 2_000 }, **options, unknown_nisab_on: [ START ]).sole.started_on
    assert_equal :missing_data, track({ START => 2_000 }, **options, unknown_nisab_on: [ due ]).sole.stop_reason

    dates = (START..START + 1).to_a
    [ [ nil, :missing_data ], [ 0, :wealth_gone ], [ -1, :wealth_gone ] ].each do |value, reason|
      tracker = Zakat::HawlTracker.new(dates: dates, wealth: { START => 2_000, START + 1 => value },
        nisab: { START => NISAB }, hawl_method: :start_end)
      assert_equal reason, tracker.hawls.sole.stop_reason
    end
  end

  private
    def track(wealth_changes, through:, nisab: { START => NISAB }, unknown_nisab_on: [], **options)
      dates = (START..through).to_a
      wealth = carry(wealth_changes, dates)
      nisab_by_date = carry(nisab, dates)
      unknown_nisab_on.each { |date| nisab_by_date[date] = nil }

      Zakat::HawlTracker.new(dates: dates, wealth: wealth, nisab: nisab_by_date, **options).hawls
    end

    def carry(changes, dates)
      value = nil
      dates.index_with do |date|
        value = changes[date].nil? ? value : BigDecimal(changes[date].to_s)
      end
    end
end
