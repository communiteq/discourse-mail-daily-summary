# frozen_string_literal: true

require "rails_helper"

describe "Unsubscribing from the daily summary" do
  fab!(:user) { Fabricate(:user) }

  before do
    SiteSetting.mail_daily_summary_enabled = true
    SiteSetting.mail_daily_summary_enable_as_default = false
    user.custom_fields["user_mlm_daily_summary_enabled"] = true
    user.save_custom_fields(true)
  end

  let(:key) { UnsubscribeKey.create_key_for(user, MailDailySummary::UNSUBSCRIBE) }

  def summary_enabled?
    user.reload.custom_fields["user_mlm_daily_summary_enabled"]
  end

  def targeted?
    Jobs::EnqueueMailDailySummary.new.target_daily_users.include?(user.id)
  end

  it "is targeted before unsubscribing (sanity check)" do
    expect(targeted?).to eq(true)
  end

  it "one-click unsubscribe (List-Unsubscribe-Post) stops the summary" do
    post "/email/unsubscribe/#{key}", params: { "List-Unsubscribe" => "One-Click" }

    expect(response.status).to be_between(200, 399)
    expect(summary_enabled?).to eq(false)
    expect(targeted?).to eq(false)
  end

  it "ticking \"don't send me any mail\" stops the summary" do
    post "/email/unsubscribe/#{key}", params: { unsubscribe_all: "1" }

    expect(summary_enabled?).to eq(false)
    expect(targeted?).to eq(false)
  end

  it "ticking only the summary box stops the summary and leaves other email alone" do
    # Start from values that unsubscribe_all would change, so a leak would show.
    SiteSetting.disable_mailing_list_mode = false
    user.user_option.update!(
      email_level: UserOption.email_level_types[:always],
      email_messages_level: UserOption.email_level_types[:always],
      email_digests: true,
      mailing_list_mode: true,
    )

    post "/email/unsubscribe/#{key}", params: { unsubscribe_daily_summaries: "1" }

    expect(summary_enabled?).to eq(false)
    expect(targeted?).to eq(false)
    option = UserOption.find_by(user_id: user.id)
    expect(option.email_level).to eq(UserOption.email_level_types[:always])
    expect(option.email_messages_level).to eq(UserOption.email_level_types[:always])
    expect(option.email_digests).to eq(true)
    expect(option.mailing_list_mode).to eq(true)
  end

  it "submitting the form with no boxes ticked changes nothing" do
    post "/email/unsubscribe/#{key}", params: {}

    expect(summary_enabled?).to eq(true)
  end

  it "the unsubscribe page shows the summary box already ticked" do
    get "/email/unsubscribe/#{key}"

    expect(response.status).to eq(200)
    box = Nokogiri::HTML5(response.body).at_css("input[name='unsubscribe_daily_summaries']")
    expect(box).to be_present
    expect(box["checked"]).to be_present
  end

  it "a member who turned all other email off but kept the summary still gets it" do
    user.user_option.update!(
      email_level: UserOption.email_level_types[:never],
      email_messages_level: UserOption.email_level_types[:never],
      email_digests: false,
    )

    expect(targeted?).to eq(true)
  end

  context "when the summary is on by default" do
    fab!(:default_user) { Fabricate(:user) }

    let(:default_key) { UnsubscribeKey.create_key_for(default_user, MailDailySummary::UNSUBSCRIBE) }

    before { SiteSetting.mail_daily_summary_enable_as_default = true }

    it "one-click unsubscribe stops it for a member who never set the option" do
      ids = -> { Jobs::EnqueueMailDailySummary.new.target_daily_users }
      expect(ids.call).to include(default_user.id)

      post "/email/unsubscribe/#{default_key}", params: { "List-Unsubscribe" => "One-Click" }

      expect(ids.call).not_to include(default_user.id)
    end
  end
end
