# Civil tabular Hijri calendar (scheme II). Only the final month varies,
# so the day within the year identifies the anniversary without converting
# the rest of Sure's Gregorian dates or consulting a provider.
module Zakat::HijriCalendar
  EPOCH = Date.new(622, 7, 16, Date::JULIAN).jd
  LEAP_YEARS = [ 2, 5, 7, 10, 13, 16, 18, 21, 24, 26, 29 ].freeze
  YEAR_LENGTHS = (1..30).map { |year| LEAP_YEARS.include?(year) ? 355 : 354 }.freeze
  CYCLE_DAYS = YEAR_LENGTHS.sum

  def self.anniversary(date)
    year, day = year_and_day(date)
    # 30 Dhu al-Hijjah has no counterpart in the next (common) year.
    date + (day == 354 ? 354 : YEAR_LENGTHS[(year - 1) % 30])
  end

  def self.parts(date)
    year, day = year_and_day(date)
    # Month pairs alternate 30 and 29 days. The leap day ends month 12.
    return [ year, 12, 30 ] if day == 354

    pair, offset = day.divmod(59)
    [ year, pair * 2 + 1 + offset / 30, offset % 30 + 1 ]
  end

  def self.year_and_day(date)
    cycles, day = (date.jd - EPOCH).divmod(CYCLE_DAYS)
    YEAR_LENGTHS.each_with_index do |length, index|
      return [ cycles * 30 + index + 1, day ] if day < length

      day -= length
    end
  end
  private_class_method :year_and_day
end
