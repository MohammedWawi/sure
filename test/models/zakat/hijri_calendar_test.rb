require "test_helper"

class Zakat::HijriCalendarTest < ActiveSupport::TestCase
  test "display dates include the leap day and roll over into Muharram" do
    assert_equal [ 1447, 12, 30 ], Zakat::HijriCalendar.parts(Date.new(2026, 6, 16))
    assert_equal [ 1448, 1, 1 ], Zakat::HijriCalendar.parts(Date.new(2026, 6, 17))
    assert_equal [ 1448, 7, 8 ], Zakat::HijriCalendar.parts(Date.new(2026, 12, 18))
  end

  test "civil anniversaries follow Muharram 1 in common and leap years" do
    # Civil tabular years 1446 to 1449 AH.
    dates = [ Date.new(2024, 7, 8), Date.new(2025, 6, 27), Date.new(2026, 6, 17), Date.new(2027, 6, 6) ]
    dates.each_cons(2) { |start, anniversary| assert_equal anniversary, Zakat.hawl_end(start, :lunar) }
  end

  test "the extra day of Dhu al-Hijjah maps to the final day of the next year" do
    assert_equal Date.new(2027, 6, 5), Zakat.hawl_end(Date.new(2026, 6, 16), :lunar)
  end

  test "thirty anniversaries include all eleven leap days without drift" do
    start = Date.new(2025, 7, 12)
    assert_equal start + 10_631, 30.times.reduce(start) { |date, _| Zakat.hawl_end(date, :lunar) }
  end
end
