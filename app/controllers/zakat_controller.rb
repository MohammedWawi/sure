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

  # The rules the estimate follows, rendered from docs/zakat/RULES.md so the
  # page and the document never drift. Header ids match the anchors in
  # Zakat::Rules::RULE_SECTIONS, which the rule pills link to.
  def rules
    renderer = Redcarpet::Render::HTML.new(with_toc_data: true, link_attributes: { target: "_blank", rel: "noopener noreferrer" })
    markdown = Redcarpet::Markdown.new(renderer, autolink: true, tables: true, fenced_code_blocks: true, superscript: true)
    @rules_html = markdown.render(File.read(Rails.root.join(Zakat::Rules::RULES_DOC_PATH)))

    @breadcrumbs = [
      [ t("breadcrumbs.home"), root_path ],
      [ t("breadcrumbs.zakat"), zakat_path ],
      [ t("breadcrumbs.zakat_rules"), nil ]
    ]
  end
end
