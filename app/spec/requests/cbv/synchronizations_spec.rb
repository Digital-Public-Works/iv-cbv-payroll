require "rails_helper"

# Through the full stack, so the session really is written to the cookie.
RSpec.describe "Sync page", type: :request do
  prepend_before { host! "sandbox.verifymyincome.org" }

  before { get "/start/#{create(:cbv_flow_invitation).auth_token}" }

  it "renders for an account id too long to fit in the session cookie" do
    get "/cbv/synchronizations", params: { user: { account_id: "a" * 5000 } }

    expect(response).to have_http_status(:ok)
  end
end
