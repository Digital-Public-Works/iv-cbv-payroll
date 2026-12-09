class AddPinwheelEnvironmentToPartnerConfig < ActiveRecord::Migration[8.1]
  def change
    add_column :partner_configs, :pinwheel_environment, :string
  end
end
