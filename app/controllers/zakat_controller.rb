class ZakatController < ApplicationController
  before_action :require_preview_features!

  def show
    @as_of = Date.current
    @zakat_enabled = Current.user.zakat_enabled?

    if @zakat_enabled
      @assessment = Current.family.zakat_assessment(as_of: @as_of, user: Current.user, fetch_prices: true)
      @profile = Current.family.zakat_profile || Current.family.build_zakat_profile
      @profile_editable = Current.user.admin?
      @editable_account_ids = Current.family.accounts.writable_by(Current.user).pluck(:id)
      @hidden_accounts_count = Current.family.accounts.where(status: "active").count - Current.user.accessible_accounts.where(status: "active").count
      @prices = Current.family.zakat_metal_prices.order(date: :desc, metal: :asc).limit(10)
      @new_price = Current.family.zakat_metal_prices.new(
        date: @as_of,
        metal: Current.user.zakat_options[:nisab_metal].to_s,
        currency: Current.family.primary_currency_code
      )
    end

    @breadcrumbs = [ [ t("breadcrumbs.home"), root_path ], [ t("breadcrumbs.zakat"), nil ] ]
  end
end
