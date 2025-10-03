module bonding_prediction_market::poolo {
    use aptos_framework::fungible_asset::{Self, MintRef, TransferRef, BurnRef, Metadata, FungibleAsset};
    use aptos_framework::object::{Self, Object};
    use aptos_framework::primary_fungible_store;
    use std::error;
    use std::signer;
    use std::string::utf8;
    use std::option;

    /// The token does not exist
    const ETOKEN_DOES_NOT_EXIST: u64 = 1;
    /// The provided signer is not the admin
    const ENOT_ADMIN: u64 = 2;
    /// Insufficient balance to burn
    const EINSUFFICIENT_BALANCE: u64 = 3;

    const ASSET_SYMBOL: vector<u8> = b"POOLO";
    const ASSET_NAME: vector<u8> = b"POOLO";
    const ASSET_DECIMALS: u8 = 6;
    const INITIAL_SUPPLY: u64 = 1000000000000; // 1,000,000 POOLO with 6 decimals

    #[resource_group_member(group = aptos_framework::object::ObjectGroup)]
    struct ManagedFungibleAsset has key {
        mint_ref: MintRef,
        transfer_ref: TransferRef,
        burn_ref: BurnRef,
        admin: address,
    }

    /// Initialize function called when publishing the module.
    fun init_module(admin: &signer) {
        let constructor_ref = object::create_named_object(admin, ASSET_SYMBOL);
        primary_fungible_store::create_primary_store_enabled_fungible_asset(
            &constructor_ref,
            option::none(),
            utf8(ASSET_NAME), /* name */
            utf8(ASSET_SYMBOL), /* symbol */
            ASSET_DECIMALS, /* decimals */
            utf8(b"https://poolo.finance/logo.png"), /* icon */
            utf8(b"https://poolo.finance"), /* project */
        );

        // Create mint/burn/transfer refs for managing the asset
        let mint_ref = fungible_asset::generate_mint_ref(&constructor_ref);
        let transfer_ref = fungible_asset::generate_transfer_ref(&constructor_ref);
        let burn_ref = fungible_asset::generate_burn_ref(&constructor_ref);
        let admin_addr = signer::address_of(admin);

        // Mint initial supply to admin before storing refs
        let asset_metadata = object::object_from_constructor_ref<Metadata>(&constructor_ref);
        let admin_store = primary_fungible_store::ensure_primary_store_exists(admin_addr, asset_metadata);
        let fa = fungible_asset::mint(&mint_ref, INITIAL_SUPPLY);
        fungible_asset::deposit_with_ref(&transfer_ref, admin_store, fa);

        // Store the refs in a resource
        let managed_fungible_asset = ManagedFungibleAsset {
            mint_ref,
            transfer_ref,
            burn_ref,
            admin: admin_addr,
        };
        move_to(&object::generate_signer(&constructor_ref), managed_fungible_asset);
    }

    #[view]
    /// Return the address of the managed fungible asset that's created when this module is deployed.
    public fun get_metadata(): Object<Metadata> {
        let asset_address = object::create_object_address(&@bonding_prediction_market, ASSET_SYMBOL);
        object::address_to_object<Metadata>(asset_address)
    }

    /// Mint tokens to a recipient (admin only)
    public entry fun mint(admin: &signer, to: address, amount: u64) acquires ManagedFungibleAsset {
        let asset = get_metadata();
        let asset_address = object::object_address(&asset);
        let managed_fungible_asset = borrow_global<ManagedFungibleAsset>(asset_address);
        assert!(signer::address_of(admin) == managed_fungible_asset.admin, error::permission_denied(ENOT_ADMIN));
        
        let to_wallet = primary_fungible_store::ensure_primary_store_exists(to, asset);
        let fa = fungible_asset::mint(&managed_fungible_asset.mint_ref, amount);
        fungible_asset::deposit_with_ref(&managed_fungible_asset.transfer_ref, to_wallet, fa);
    }

    /// Burn tokens from the signer's account
    public entry fun burn(from: &signer, amount: u64) acquires ManagedFungibleAsset {
        let asset = get_metadata();
        let managed_fungible_asset = borrow_global<ManagedFungibleAsset>(object::object_address(&asset));
        let from_wallet = primary_fungible_store::primary_store(signer::address_of(from), asset);
        
        // Check if user has sufficient balance
        let balance = fungible_asset::balance(from_wallet);
        assert!(balance >= amount, error::invalid_argument(EINSUFFICIENT_BALANCE));
        
        let fa = fungible_asset::withdraw_with_ref(&managed_fungible_asset.transfer_ref, from_wallet, amount);
        fungible_asset::burn(&managed_fungible_asset.burn_ref, fa);
    }

    /// Transfer tokens between accounts (standard transfer)
    public entry fun transfer(from: &signer, to: address, amount: u64) {
        let asset = get_metadata();
        primary_fungible_store::transfer(from, asset, to, amount);
    }

    /// Freeze an account's ability to receive/send this asset (admin only)
    public entry fun freeze_account(admin: &signer, account: address) acquires ManagedFungibleAsset {
        let asset = get_metadata();
        let asset_address = object::object_address(&asset);
        let managed_fungible_asset = borrow_global<ManagedFungibleAsset>(asset_address);
        assert!(signer::address_of(admin) == managed_fungible_asset.admin, error::permission_denied(ENOT_ADMIN));
        
        let wallet = primary_fungible_store::ensure_primary_store_exists(account, asset);
        fungible_asset::set_frozen_flag(&managed_fungible_asset.transfer_ref, wallet, true);
    }

    /// Unfreeze an account (admin only)
    public entry fun unfreeze_account(admin: &signer, account: address) acquires ManagedFungibleAsset {
        let asset = get_metadata();
        let asset_address = object::object_address(&asset);
        let managed_fungible_asset = borrow_global<ManagedFungibleAsset>(asset_address);
        assert!(signer::address_of(admin) == managed_fungible_asset.admin, error::permission_denied(ENOT_ADMIN));
        
        let wallet = primary_fungible_store::ensure_primary_store_exists(account, asset);
        fungible_asset::set_frozen_flag(&managed_fungible_asset.transfer_ref, wallet, false);
    }

    /// Withdraw fungible asset from the given account (for integration purposes)
    public fun withdraw(account: &signer, amount: u64): FungibleAsset acquires ManagedFungibleAsset {
        let asset = get_metadata();
        let managed_fungible_asset = borrow_global<ManagedFungibleAsset>(object::object_address(&asset));
        let account_wallet = primary_fungible_store::primary_store(signer::address_of(account), asset);
        fungible_asset::withdraw_with_ref(&managed_fungible_asset.transfer_ref, account_wallet, amount)
    }

    /// Deposit fungible asset to the given account (for integration purposes)
    public fun deposit(account: address, fa: FungibleAsset) acquires ManagedFungibleAsset {
        let asset = get_metadata();
        let managed_fungible_asset = borrow_global<ManagedFungibleAsset>(object::object_address(&asset));
        let account_wallet = primary_fungible_store::ensure_primary_store_exists(account, asset);
        fungible_asset::deposit_with_ref(&managed_fungible_asset.transfer_ref, account_wallet, fa);
    }

    #[view]
    public fun balance(account: address): u64 {
        let asset = get_metadata();
        if (primary_fungible_store::primary_store_exists(account, asset)) {
            primary_fungible_store::balance(account, asset)
        } else {
            0
        }
    }

    #[view]
    public fun is_frozen(account: address): bool {
        let asset = get_metadata();
        if (primary_fungible_store::primary_store_exists(account, asset)) {
            let wallet = primary_fungible_store::primary_store(account, asset);
            fungible_asset::is_frozen(wallet)
        } else {
            false
        }
    }

    #[view]
    public fun supply(): u128 {
        let asset = get_metadata();
        option::get_with_default(&fungible_asset::supply(asset), 0)
    }

    /// Public faucet function - allows any user to mint 10 POOLO tokens to themselves
    /// This function directly mints new tokens (for testing purposes)
    public entry fun claim_faucet(user: &signer) acquires ManagedFungibleAsset {
        let asset = get_metadata();
        let asset_address = object::object_address(&asset);
        let managed_fungible_asset = borrow_global<ManagedFungibleAsset>(asset_address);
        
        let user_addr = signer::address_of(user);
        let faucet_amount = 10000000u64; // 10 POOLO with 6 decimals
        
        // Ensure user has a store
        let user_store = primary_fungible_store::ensure_primary_store_exists(user_addr, asset);
        
        // Mint tokens directly to user (no admin check needed for faucet)
        let fa = fungible_asset::mint(&managed_fungible_asset.mint_ref, faucet_amount);
        fungible_asset::deposit_with_ref(&managed_fungible_asset.transfer_ref, user_store, fa);
    }

    #[test_only]
    /// Initialize module for testing
    public fun init_module_for_test(admin: &signer) {
        init_module(admin);
    }
}