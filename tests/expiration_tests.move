#[test_only]
module bonding_prediction_market::expiration_tests {
    use aptos_framework::account;
    use aptos_framework::timestamp;
    use bonding_prediction_market::prediction_market;

    // Test that expiration functionality is properly integrated
    #[test]
    public fun test_market_expiration_view_functions() {
        // Initialize timestamp for testing
        timestamp::set_time_has_started_for_testing(&account::create_signer_for_test(@0x1));
        timestamp::update_global_time_for_test_secs(1000000);

        let admin = &account::create_signer_for_test(@bonding_prediction_market);
        let admin_addr = @bonding_prediction_market;
        account::create_account_for_test(admin_addr);
        
        // Initialize the prediction market module
        prediction_market::init_module_for_test(admin);
        
        // Test expiration view functions for non-existent market
        let (expiration_timestamp, is_expired) = prediction_market::get_market_expiration(999);
        assert!(expiration_timestamp == 0, 0);
        assert!(is_expired == true, 1); // Non-existent markets should be considered expired
        
        // Test tradeable check for non-existent market
        let is_tradeable = prediction_market::is_market_tradeable(999);
        assert!(is_tradeable == false, 2);
        
        // Test that get_market_info now returns 7 values including expiration
        let (state, outcome, q_yes, q_no, total_yes_shares, total_no_shares, expiration) = prediction_market::get_market_info(999);
        assert!(state == 0, 3);
        assert!(outcome == 0, 4);
        assert!(q_yes == 0, 5);
        assert!(q_no == 0, 6);
        assert!(total_yes_shares == 0, 7);
        assert!(total_no_shares == 0, 8);
        assert!(expiration == 0, 9);
    }
}