namespace :zakat do
  desc "Add a demo family with accounts for every Zakat rule (ZAKAT_DEMO_EMAIL to set the sign-in email)"
  task demo: :environment do
    email = ENV.fetch("ZAKAT_DEMO_EMAIL", Demo::ZakatFamilyGenerator::DEFAULT_EMAIL)
    family = Demo::ZakatFamilyGenerator.new(email: email).generate!

    puts "Zakat demo family ready: #{family.accounts.count} accounts. Sign in as #{email} with the demo password and open /zakat."
  end
end
