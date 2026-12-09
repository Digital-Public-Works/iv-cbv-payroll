class AddArgyleAndPinwheelEnabledToPartnerConfigs < ActiveRecord::Migration[8.1]
  def change
    add_column :partner_configs, :argyle_enabled, :boolean, default: true, null: false
    add_column :partner_configs, :pinwheel_enabled, :boolean, default: false, null: false
  end
end
