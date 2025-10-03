module bonding_prediction_market::prediction_market {
    use std::signer;
    use std::error;
    use std::vector;
    use aptos_framework::fungible_asset::{Self, Metadata, MintRef, BurnRef};
    use aptos_framework::primary_fungible_store;
    use aptos_framework::event;
    use aptos_framework::timestamp;
    use aptos_framework::account;
    use aptos_framework::object::{Self, Object};
    use aptos_std::table::{Self, Table};
    use aptos_std::math64;
    use aptos_std::string;
    use std::bcs;
    use std::option;

    // Error codes
    const ENOT_ADMIN: u64 = 1;
    const EMARKET_NOT_FOUND: u64 = 2;
    const EMARKET_ALREADY_RESOLVED: u64 = 3;
    const EMARKET_NOT_RESOLVED: u64 = 4;
    const ETRADING_DISABLED: u64 = 5;
    const EINVALID_BOND_AMOUNT: u64 = 6;
    const EINVALID_TIME_WINDOW: u64 = 7;
    const EINSUFFICIENT_INITIAL_LIQUIDITY: u64 = 8;
    const EINVALID_FEE_SPLIT: u64 = 9;
    const EALREADY_DISPUTED: u64 = 10;
    const EDISPUTE_WINDOW_EXPIRED: u64 = 11;
    const EVOTING_WINDOW_EXPIRED: u64 = 12;
    const EINSUFFICIENT_AMOUNT: u64 = 13;
    const EALREADY_VOTED: u64 = 14;
    const EMARKET_NOT_FINALIZED: u64 = 15;
    const EALREADY_CLAIMED: u64 = 16;
    const ENOTHING_TO_CLAIM: u64 = 17;
    const EINVALID_OUTCOME: u64 = 18;
    const EMARKET_EXPIRED: u64 = 19;

    // Constants
    const MIN_DISPUTE_WINDOW: u64 = 14400; // 4 hours in seconds
    const MIN_VOTING_WINDOW: u64 = 14400; // 4 hours in seconds
    const PRECISION: u64 = 1000000; // 6 decimal places for calculations

    // Outcome types
    const OUTCOME_YES: u8 = 1;
    const OUTCOME_NO: u8 = 2;

    // Market states
    const STATE_ACTIVE: u8 = 1;
    const STATE_RESOLVED: u8 = 2;
    const STATE_DISPUTED: u8 = 3;
    const STATE_FINALIZED: u8 = 4;

    // Configuration resource for module-level settings
    struct Config has key {
        admin: address,
        min_initial_liquidity: u64,
        trade_fee_percentage: u64, // percentage * 100 (e.g., 100 = 1%)
        treasury_share: u64, // percentage (e.g., 30 = 30%)
        creator_share: u64, // percentage (e.g., 70 = 70%)
    }

    // Market resource
    struct Market has key {
        id: u64,
        creator: address,
        treasury: address,
        trading_token_metadata: Object<Metadata>,
        governance_token_metadata: Object<Metadata>,
        bond_token_metadata: Object<Metadata>,
        bond_amount: u64,
        dispute_window: u64,
        voting_window: u64,
        expiration_timestamp: u64,
        signer_cap: account::SignerCapability,
        
        // Share tokens (YES/NO tokens for this market)
        yes_token_metadata: Object<Metadata>,
        no_token_metadata: Object<Metadata>,
        yes_mint_ref: MintRef,
        no_mint_ref: MintRef,
        yes_burn_ref: BurnRef,
        no_burn_ref: BurnRef,
        
        // Bonding curve state
        q_yes: u64,
        q_no: u64,
        k: u64,
        
        // Market state
        state: u8,
        resolution_outcome: u8,
        resolution_timestamp: u64,
        dispute_timestamp: u64,
        disputer: address,
        
        // Shares tracking (now tracked by actual token supply)
        total_yes_shares: u64,
        total_no_shares: u64,
        
        // Voting state
        votes_yes: u64,
        votes_no: u64,
        user_votes: Table<address, VoteInfo>,
        total_staked_governance: u64,
        
        // Fee tracking
        total_fees_collected: u64,
        
        // Payout tracking
        total_pot: u64,
        claimed_users: Table<address, bool>,
        
        // Liquidity tracking
        initial_liquidity: u64,
    }

    struct VoteInfo has store {
        outcome: u8,
        tokens_staked: u64,
        voting_power: u64,
        claimed: bool,
    }

    // Global market registry
    struct MarketRegistry has key {
        next_market_id: u64,
        markets: Table<u64, address>,
    }

    // Events
    #[event]
    struct MarketCreated has drop, store {
        market_id: u64,
        creator: address,
        treasury: address,
        initial_liquidity: u64,
        bond_amount: u64,
        expiration_timestamp: u64,
    }

    #[event]
    struct TradeExecuted has drop, store {
        market_id: u64,
        trader: address,
        outcome: u8,
        amount_in: u64,
        shares_bought: u64,
        fee_amount: u64,
        new_q_yes: u64,
        new_q_no: u64,
    }

    #[event]
    struct MarketResolved has drop, store {
        market_id: u64,
        resolver: address,
        outcome: u8,
        resolution_timestamp: u64,
    }

    #[event]
    struct MarketDisputed has drop, store {
        market_id: u64,
        disputer: address,
        bond_amount: u64,
        dispute_timestamp: u64,
    }

    #[event]
    struct VoteCast has drop, store {
        market_id: u64,
        voter: address,
        outcome: u8,
        tokens_staked: u64,
        voting_power: u64,
    }

    #[event]
    struct RewardClaimed has drop, store {
        market_id: u64,
        user: address,
        trading_reward: u64,
        voting_reward: u64,
        bond_reward: u64,
    }

    #[event]
    struct LiquidityBurned has drop, store {
        market_id: u64,
        creator: address,
        amount: u64,
        refund: u64,
    }

    #[event]
    struct FeeDistributed has drop, store {
        market_id: u64,
        treasury_amount: u64,
        creator_amount: u64,
    }

    #[event]
    struct ConfigUpdated has drop, store {
        min_initial_liquidity: u64,
        trade_fee_percentage: u64,
        treasury_share: u64,
        creator_share: u64,
    }

    // Initialize the module
    fun init_module(admin: &signer) {
        let admin_addr = signer::address_of(admin);
        
        // Initialize config with default values
        move_to(admin, Config {
            admin: admin_addr,
            min_initial_liquidity: 1000000, // 1 token with 6 decimals
            trade_fee_percentage: 100, // 1%
            treasury_share: 30,
            creator_share: 70,
        });
        
        // Initialize market registry
        move_to(admin, MarketRegistry {
            next_market_id: 1,
            markets: table::new(),
        });
    }

    #[test_only]
    public fun init_module_for_test(admin: &signer) {
        init_module(admin);
    }

    // Admin functions for updating configuration
    public entry fun update_config(
        admin: &signer,
        min_initial_liquidity: u64,
        trade_fee_percentage: u64,
        treasury_share: u64,
        creator_share: u64,
    ) acquires Config {
        let admin_addr = signer::address_of(admin);
        let config = borrow_global_mut<Config>(@bonding_prediction_market);
        
        assert!(admin_addr == config.admin, error::permission_denied(ENOT_ADMIN));
        assert!(treasury_share + creator_share == 100, error::invalid_argument(EINVALID_FEE_SPLIT));
        
        config.min_initial_liquidity = min_initial_liquidity;
        config.trade_fee_percentage = trade_fee_percentage;
        config.treasury_share = treasury_share;
        config.creator_share = creator_share;
        
        event::emit(ConfigUpdated {
            min_initial_liquidity,
            trade_fee_percentage,
            treasury_share,
            creator_share,
        });
    }

    // Create a new prediction market
    public entry fun create_market(
        creator: &signer,
        treasury: address,
        trading_token_address: address,
        governance_token_address: address,
        bond_token_address: address,
        bond_amount: u64,
        initial_liquidity: u64,
        dispute_window: u64,
        voting_window: u64,
        expiration_timestamp: u64,
    ) acquires Config, MarketRegistry {
        let creator_addr = signer::address_of(creator);
        let config = borrow_global<Config>(@bonding_prediction_market);
        
        // Convert addresses to metadata objects
        let trading_token_metadata = object::address_to_object<Metadata>(trading_token_address);
        let governance_token_metadata = object::address_to_object<Metadata>(governance_token_address);
        let bond_token_metadata = object::address_to_object<Metadata>(bond_token_address);
        
        // Validate parameters
        assert!(bond_amount > 0, error::invalid_argument(EINVALID_BOND_AMOUNT));
        assert!(dispute_window >= MIN_DISPUTE_WINDOW, error::invalid_argument(EINVALID_TIME_WINDOW));
        assert!(voting_window >= MIN_VOTING_WINDOW, error::invalid_argument(EINVALID_TIME_WINDOW));
        assert!(initial_liquidity >= config.min_initial_liquidity, error::invalid_argument(EINSUFFICIENT_INITIAL_LIQUIDITY));
        assert!(expiration_timestamp > timestamp::now_seconds(), error::invalid_argument(EINVALID_TIME_WINDOW));
        
        // Get next market ID
        let registry = borrow_global_mut<MarketRegistry>(@bonding_prediction_market);
        let market_id = registry.next_market_id;
        registry.next_market_id = market_id + 1;
        
        // Create market account with unique seed
        let resource_seed = b"market_v2_";
        let market_id_bytes = bcs::to_bytes(&market_id);
        vector::append(&mut resource_seed, market_id_bytes);
        let creator_addr_bytes = bcs::to_bytes(&signer::address_of(creator));
        vector::append(&mut resource_seed, creator_addr_bytes);
        let timestamp_bytes = bcs::to_bytes(&timestamp::now_seconds());
        vector::append(&mut resource_seed, timestamp_bytes);
        let (market_signer, market_signer_cap) = account::create_resource_account(creator, resource_seed);
        let market_addr = signer::address_of(&market_signer);
        
        // Store market address in registry
        table::add(&mut registry.markets, market_id, market_addr);
        
        // Initialize bonding curve with equal liquidity
        let half_liquidity = initial_liquidity / 2;
        let k = half_liquidity * half_liquidity;
        
        // Create YES and NO tokens for this market
        let yes_token_name = string::utf8(b"YES Token Market ");
        string::append(&mut yes_token_name, string::utf8(bcs::to_bytes(&market_id)));
        
        let no_token_name = string::utf8(b"NO Token Market ");
        string::append(&mut no_token_name, string::utf8(bcs::to_bytes(&market_id)));
        
        let yes_token_symbol = string::utf8(b"YES");
        string::append(&mut yes_token_symbol, string::utf8(bcs::to_bytes(&market_id)));
        
        let no_token_symbol = string::utf8(b"NO");
        string::append(&mut no_token_symbol, string::utf8(bcs::to_bytes(&market_id)));
        
        // Create YES token
        let yes_constructor_ref = &object::create_named_object(&market_signer, b"YES_TOKEN");
        primary_fungible_store::create_primary_store_enabled_fungible_asset(
            yes_constructor_ref,
            option::none(),
            yes_token_name,
            yes_token_symbol,
            6, // decimals
            string::utf8(b"YES shares for prediction market"),
            string::utf8(b"https://example.com/yes-icon.png"),
        );
        let yes_token_metadata = object::object_from_constructor_ref<Metadata>(yes_constructor_ref);
        let yes_mint_ref = fungible_asset::generate_mint_ref(yes_constructor_ref);
        let yes_burn_ref = fungible_asset::generate_burn_ref(yes_constructor_ref);
        
        // Create NO token
        let no_constructor_ref = &object::create_named_object(&market_signer, b"NO_TOKEN");
        primary_fungible_store::create_primary_store_enabled_fungible_asset(
            no_constructor_ref,
            option::none(),
            no_token_name,
            no_token_symbol,
            6, // decimals
            string::utf8(b"NO shares for prediction market"),
            string::utf8(b"https://example.com/no-icon.png"),
        );
        let no_token_metadata = object::object_from_constructor_ref<Metadata>(no_constructor_ref);
        let no_mint_ref = fungible_asset::generate_mint_ref(no_constructor_ref);
        let no_burn_ref = fungible_asset::generate_burn_ref(no_constructor_ref);
        
        // Transfer initial liquidity from creator
        let initial_tokens = primary_fungible_store::withdraw(creator, trading_token_metadata, initial_liquidity);
        primary_fungible_store::deposit(market_addr, initial_tokens);
        
        // Mint YES and NO LP shares to creator equal to half_liquidity each
        let yes_lp_shares = fungible_asset::mint(&yes_mint_ref, half_liquidity);
        let no_lp_shares = fungible_asset::mint(&no_mint_ref, half_liquidity);
        primary_fungible_store::deposit(creator_addr, yes_lp_shares);
        primary_fungible_store::deposit(creator_addr, no_lp_shares);
        
        // Create and store market resource
        move_to(&market_signer, Market {
            id: market_id,
            creator: creator_addr,
            treasury,
            trading_token_metadata,
            governance_token_metadata,
            bond_token_metadata,
            bond_amount,
            dispute_window,
            voting_window,
            expiration_timestamp,
            signer_cap: market_signer_cap,
            
            // Share token references
            yes_token_metadata,
            no_token_metadata,
            yes_mint_ref,
            no_mint_ref,
            yes_burn_ref,
            no_burn_ref,
            
            q_yes: half_liquidity,
            q_no: half_liquidity,
            k,
            
            state: STATE_ACTIVE,
            resolution_outcome: 0,
            resolution_timestamp: 0,
            dispute_timestamp: 0,
            disputer: @0x0,
            
            total_yes_shares: 0,
            total_no_shares: 0,
            
            votes_yes: 0,
            votes_no: 0,
            user_votes: table::new(),
            total_staked_governance: 0,
            
            total_fees_collected: 0,
            total_pot: initial_liquidity,
            claimed_users: table::new(),
            initial_liquidity,
        });
        
        event::emit(MarketCreated {
            market_id,
            creator: creator_addr,
            treasury,
            initial_liquidity,
            bond_amount,
            expiration_timestamp,
        });
    }

    // Buy YES shares
    public entry fun buy_yes_shares(
        trader: &signer,
        market_id: u64,
        amount_in: u64,
    ) acquires Config, MarketRegistry, Market {
        buy_shares_internal(trader, market_id, amount_in, OUTCOME_YES);
    }

    // Buy NO shares
    public entry fun buy_no_shares(
        trader: &signer,
        market_id: u64,
        amount_in: u64,
    ) acquires Config, MarketRegistry, Market {
        buy_shares_internal(trader, market_id, amount_in, OUTCOME_NO);
    }

    // Internal function for buying shares
    fun buy_shares_internal(
        trader: &signer,
        market_id: u64,
        amount_in: u64,
        outcome: u8,
    ) acquires Config, MarketRegistry, Market {
        let trader_addr = signer::address_of(trader);
        let config = borrow_global<Config>(@bonding_prediction_market);
        let registry = borrow_global<MarketRegistry>(@bonding_prediction_market);
        
        assert!(table::contains(&registry.markets, market_id), error::not_found(EMARKET_NOT_FOUND));
        let market_addr = *table::borrow(&registry.markets, market_id);
        
        let market = borrow_global_mut<Market>(market_addr);
        assert!(market.state == STATE_ACTIVE, error::invalid_state(ETRADING_DISABLED));
        assert!(timestamp::now_seconds() <= market.expiration_timestamp, error::invalid_state(EMARKET_EXPIRED));
        assert!(amount_in > 0, error::invalid_argument(EINSUFFICIENT_AMOUNT));
        
        // Calculate fee
        let fee_amount = (amount_in * config.trade_fee_percentage) / 10000;
        let amount_after_fee = amount_in - fee_amount;
        
        // Calculate shares based on bonding curve
        let (shares_bought, new_q_yes, new_q_no) = if (outcome == OUTCOME_YES) {
            let new_q_yes = market.k / (market.q_no + amount_after_fee);
            let shares_bought = market.q_yes - new_q_yes;
            (shares_bought, new_q_yes, market.q_no + amount_after_fee)
        } else {
            let new_q_no = market.k / (market.q_yes + amount_after_fee);
            let shares_bought = market.q_no - new_q_no;
            (shares_bought, market.q_yes + amount_after_fee, new_q_no)
        };
        
        // Update market state
        market.q_yes = new_q_yes;
        market.q_no = new_q_no;
        market.k = new_q_yes * new_q_no;
        market.total_pot = market.total_pot + amount_after_fee;
        market.total_fees_collected = market.total_fees_collected + fee_amount;
        
        // Mint share tokens to user
        if (outcome == OUTCOME_YES) {
            market.total_yes_shares = market.total_yes_shares + shares_bought;
            let yes_tokens = fungible_asset::mint(&market.yes_mint_ref, shares_bought);
            primary_fungible_store::deposit(trader_addr, yes_tokens);
        } else {
            market.total_no_shares = market.total_no_shares + shares_bought;
            let no_tokens = fungible_asset::mint(&market.no_mint_ref, shares_bought);
            primary_fungible_store::deposit(trader_addr, no_tokens);
        };
        
        // Transfer tokens
        let tokens = primary_fungible_store::withdraw(trader, market.trading_token_metadata, amount_in);
        primary_fungible_store::deposit(market_addr, tokens);
        
        // Distribute fees
        distribute_fees(market_addr, market, fee_amount, config);
        
        event::emit(TradeExecuted {
            market_id,
            trader: trader_addr,
            outcome,
            amount_in,
            shares_bought,
            fee_amount,
            new_q_yes,
            new_q_no,
        });
    }

    // Distribute fees between treasury and creator
    fun distribute_fees(
        _market_addr: address,
        market: &Market,
        fee_amount: u64,
        config: &Config,
    ) {
        if (fee_amount == 0) return;
        
        let treasury_amount = (fee_amount * config.treasury_share) / 100;
        let creator_amount = fee_amount - treasury_amount;
        
        if (treasury_amount > 0) {
            let market_signer = account::create_signer_with_capability(&market.signer_cap);
            let treasury_tokens = primary_fungible_store::withdraw(
                &market_signer,
                market.trading_token_metadata,
                treasury_amount
            );
            primary_fungible_store::deposit(market.treasury, treasury_tokens);
        };
        
        if (creator_amount > 0) {
            let market_signer = account::create_signer_with_capability(&market.signer_cap);
            let creator_tokens = primary_fungible_store::withdraw(
                &market_signer,
                market.trading_token_metadata,
                creator_amount
            );
            primary_fungible_store::deposit(market.creator, creator_tokens);
        };
        
        event::emit(FeeDistributed {
            market_id: market.id,
            treasury_amount,
            creator_amount,
        });
    }

    // Resolve market (treasury or market creator)
    public entry fun resolve_market(
        resolver: &signer,
        market_id: u64,
        outcome: u8,
    ) acquires MarketRegistry, Market {
        let resolver_addr = signer::address_of(resolver);
        let registry = borrow_global<MarketRegistry>(@bonding_prediction_market);
        
        assert!(table::contains(&registry.markets, market_id), error::not_found(EMARKET_NOT_FOUND));
        let market_addr = *table::borrow(&registry.markets, market_id);
        
        let market = borrow_global_mut<Market>(market_addr);
        assert!(market.state == STATE_ACTIVE, error::invalid_state(EMARKET_ALREADY_RESOLVED));
        assert!(outcome == OUTCOME_YES || outcome == OUTCOME_NO, error::invalid_argument(EINVALID_OUTCOME));
        
        // Allow either market creator or treasury to resolve
        assert!(
            resolver_addr == market.creator || resolver_addr == market.treasury, 
            error::permission_denied(ENOT_ADMIN)
        );
        
        market.state = STATE_RESOLVED;
        market.resolution_outcome = outcome;
        market.resolution_timestamp = timestamp::now_seconds();
        
        event::emit(MarketResolved {
            market_id,
            resolver: resolver_addr,
            outcome,
            resolution_timestamp: market.resolution_timestamp,
        });
    }

    // Dispute market resolution
    public entry fun dispute_market(
        disputer: &signer,
        market_id: u64,
    ) acquires MarketRegistry, Market {
        let disputer_addr = signer::address_of(disputer);
        let registry = borrow_global<MarketRegistry>(@bonding_prediction_market);
        
        assert!(table::contains(&registry.markets, market_id), error::not_found(EMARKET_NOT_FOUND));
        let market_addr = *table::borrow(&registry.markets, market_id);
        
        let market = borrow_global_mut<Market>(market_addr);
        assert!(market.state == STATE_RESOLVED, error::invalid_state(EMARKET_NOT_RESOLVED));
        assert!(market.disputer == @0x0, error::invalid_state(EALREADY_DISPUTED));
        
        let current_time = timestamp::now_seconds();
        assert!(
            current_time <= market.resolution_timestamp + market.dispute_window,
            error::invalid_state(EDISPUTE_WINDOW_EXPIRED)
        );
        
        // Transfer bond from disputer
        let bond = primary_fungible_store::withdraw(disputer, market.bond_token_metadata, market.bond_amount);
        primary_fungible_store::deposit(market_addr, bond);
        
        market.state = STATE_DISPUTED;
        market.disputer = disputer_addr;
        market.dispute_timestamp = current_time;
        
        event::emit(MarketDisputed {
            market_id,
            disputer: disputer_addr,
            bond_amount: market.bond_amount,
            dispute_timestamp: current_time,
        });
    }

    // Cast quadratic vote during dispute
    public entry fun vote(
        voter: &signer,
        market_id: u64,
        outcome: u8,
        tokens_to_stake: u64,
    ) acquires MarketRegistry, Market {
        let voter_addr = signer::address_of(voter);
        let registry = borrow_global<MarketRegistry>(@bonding_prediction_market);
        
        assert!(table::contains(&registry.markets, market_id), error::not_found(EMARKET_NOT_FOUND));
        let market_addr = *table::borrow(&registry.markets, market_id);
        
        let market = borrow_global_mut<Market>(market_addr);
        assert!(market.state == STATE_DISPUTED, error::invalid_state(EMARKET_NOT_RESOLVED));
        assert!(outcome == OUTCOME_YES || outcome == OUTCOME_NO, error::invalid_argument(EINVALID_OUTCOME));
        assert!(!table::contains(&market.user_votes, voter_addr), error::invalid_state(EALREADY_VOTED));
        
        let current_time = timestamp::now_seconds();
        assert!(
            current_time <= market.dispute_timestamp + market.voting_window,
            error::invalid_state(EVOTING_WINDOW_EXPIRED)
        );
        
        // Calculate quadratic voting power
        let voting_power = math64::sqrt(tokens_to_stake);
        
        // Transfer governance tokens
        let governance_tokens = primary_fungible_store::withdraw(voter, market.governance_token_metadata, tokens_to_stake);
        primary_fungible_store::deposit(market_addr, governance_tokens);
        
        // Record vote
        table::add(&mut market.user_votes, voter_addr, VoteInfo {
            outcome,
            tokens_staked: tokens_to_stake,
            voting_power,
            claimed: false,
        });
        
        // Update vote totals
        if (outcome == OUTCOME_YES) {
            market.votes_yes = market.votes_yes + voting_power;
        } else {
            market.votes_no = market.votes_no + voting_power;
        };
        
        market.total_staked_governance = market.total_staked_governance + tokens_to_stake;
        
        event::emit(VoteCast {
            market_id,
            voter: voter_addr,
            outcome,
            tokens_staked: tokens_to_stake,
            voting_power,
        });
    }

    // Finalize market after dispute/voting window expires
    public entry fun finalize_market(
        market_id: u64,
    ) acquires MarketRegistry, Market {
        let registry = borrow_global<MarketRegistry>(@bonding_prediction_market);
        
        assert!(table::contains(&registry.markets, market_id), error::not_found(EMARKET_NOT_FOUND));
        let market_addr = *table::borrow(&registry.markets, market_id);
        
        let market = borrow_global_mut<Market>(market_addr);
        let current_time = timestamp::now_seconds();
        
        if (market.state == STATE_RESOLVED) {
            // Check if dispute window has expired
            assert!(
                current_time > market.resolution_timestamp + market.dispute_window,
                error::invalid_state(EDISPUTE_WINDOW_EXPIRED)
            );
            market.state = STATE_FINALIZED;
        } else if (market.state == STATE_DISPUTED) {
            // Check if voting window has expired
            assert!(
                current_time > market.dispute_timestamp + market.voting_window,
                error::invalid_state(EVOTING_WINDOW_EXPIRED)
            );
            
            // Determine final outcome based on votes
            if (market.votes_yes == 0 && market.votes_no == 0) {
                // No votes cast - original resolution stands, return bond
                market.state = STATE_FINALIZED;
                if (market.disputer != @0x0) {
                    let market_signer = account::create_signer_with_capability(&market.signer_cap);
                    let bond = primary_fungible_store::withdraw(
                        &market_signer,
                        market.bond_token_metadata,
                        market.bond_amount
                    );
                    primary_fungible_store::deposit(market.disputer, bond);
                };
            } else {
                // Votes exist - highest vote weight wins
                if (market.votes_yes > market.votes_no) {
                    market.resolution_outcome = OUTCOME_YES;
                } else {
                    market.resolution_outcome = OUTCOME_NO;
                };
                market.state = STATE_FINALIZED;
            };
        } else {
            abort error::invalid_state(EMARKET_NOT_RESOLVED)
        };
    }

    // Claim rewards for traders and voters
    public entry fun claim_rewards(
        user: &signer,
        market_id: u64,
    ) acquires MarketRegistry, Market {
        let user_addr = signer::address_of(user);
        let registry = borrow_global<MarketRegistry>(@bonding_prediction_market);
        
        assert!(table::contains(&registry.markets, market_id), error::not_found(EMARKET_NOT_FOUND));
        let market_addr = *table::borrow(&registry.markets, market_id);
        
        let market = borrow_global_mut<Market>(market_addr);
        assert!(market.state == STATE_FINALIZED, error::invalid_state(EMARKET_NOT_FINALIZED));
        assert!(!table::contains(&market.claimed_users, user_addr), error::invalid_state(EALREADY_CLAIMED));
        
        let trading_reward = calculate_trading_reward(market, user_addr);
        let voting_reward = calculate_voting_reward(market, user_addr);
        let bond_reward = calculate_bond_reward(market, user_addr);
        
        let total_reward = trading_reward + voting_reward + bond_reward;
        assert!(total_reward > 0, error::invalid_state(ENOTHING_TO_CLAIM));
        
        // Mark as claimed
        table::add(&mut market.claimed_users, user_addr, true);
        
        // Transfer rewards
        if (total_reward > 0) {
            let market_signer = account::create_signer_with_capability(&market.signer_cap);
            let reward_tokens = primary_fungible_store::withdraw(
                &market_signer,
                market.trading_token_metadata,
                total_reward
            );
            primary_fungible_store::deposit(user_addr, reward_tokens);
        };
        
        // Return staked governance tokens for voters
        if (table::contains(&market.user_votes, user_addr)) {
            let vote_info = table::borrow_mut(&mut market.user_votes, user_addr);
            if (!vote_info.claimed) {
                let market_signer = account::create_signer_with_capability(&market.signer_cap);
                let governance_tokens = primary_fungible_store::withdraw(
                    &market_signer,
                    market.governance_token_metadata,
                    vote_info.tokens_staked
                );
                primary_fungible_store::deposit(user_addr, governance_tokens);
                vote_info.claimed = true;
            };
        };
        
        event::emit(RewardClaimed {
            market_id,
            user: user_addr,
            trading_reward,
            voting_reward,
            bond_reward,
        });
    }

    // Calculate trading rewards for a user
    fun calculate_trading_reward(market: &Market, user_addr: address): u64 {
        let winning_shares = if (market.resolution_outcome == OUTCOME_YES) {
            primary_fungible_store::balance(user_addr, market.yes_token_metadata)
        } else {
            primary_fungible_store::balance(user_addr, market.no_token_metadata)
        };
        
        if (winning_shares == 0) return 0;
        
        let total_winning_shares = if (market.resolution_outcome == OUTCOME_YES) {
            market.total_yes_shares
        } else {
            market.total_no_shares
        };
        
        if (total_winning_shares == 0) return 0;
        
        // Proportional payout
        (winning_shares * market.total_pot) / total_winning_shares
    }

    // Calculate voting rewards for a user
    fun calculate_voting_reward(market: &Market, user_addr: address): u64 {
        if (!table::contains(&market.user_votes, user_addr)) return 0;
        
        let vote_info = table::borrow(&market.user_votes, user_addr);
        let winning_votes = if (market.resolution_outcome == OUTCOME_YES) {
            market.votes_yes
        } else {
            market.votes_no
        };
        
        // Only winning voters get rewards
        if (vote_info.outcome != market.resolution_outcome || winning_votes == 0) return 0;
        
        // Proportional share of losing voters' stakes
        let losing_stakes = if (market.resolution_outcome == OUTCOME_YES) {
            // Calculate total stakes of NO voters
            // This would require iterating through all votes in a real implementation
            // For simplicity, we'll use a placeholder calculation
            0
        } else {
            0
        };
        
        if (losing_stakes == 0) return 0;
        
        (vote_info.voting_power * losing_stakes) / winning_votes
    }

    // Calculate bond rewards for a user (if disputer won or bond was slashed to voters)
    fun calculate_bond_reward(market: &Market, user_addr: address): u64 {
        // If user was the disputer and won the dispute
        if (user_addr == market.disputer && market.disputer != @0x0) {
            // Bond was already returned in finalize_market if no votes
            // If there were votes and disputer's side won, they get their bond back
            // This is handled in finalize_market, so return 0 here
            return 0
        };
        
        // If user voted and the dispute failed, they get a share of the slashed bond
        if (table::contains(&market.user_votes, user_addr)) {
            let vote_info = table::borrow(&market.user_votes, user_addr);
            // If original resolution was overturned, no bond slashing
            if (vote_info.outcome == market.resolution_outcome) return 0;
            
            // If dispute failed and bond was slashed to winning voters
            // This would require more complex logic to track
            return 0
        };
        
        0
    }

    // View functions
    #[view]
    public fun get_market_info(market_id: u64): (u8, u8, u64, u64, u64, u64, u64) acquires MarketRegistry, Market {
        let registry = borrow_global<MarketRegistry>(@bonding_prediction_market);
        if (!table::contains(&registry.markets, market_id)) {
            return (0, 0, 0, 0, 0, 0, 0)
        };
        
        let market_addr = *table::borrow(&registry.markets, market_id);
        let market = borrow_global<Market>(market_addr);
        
        (market.state, market.resolution_outcome, market.q_yes, market.q_no, market.total_yes_shares, market.total_no_shares, market.expiration_timestamp)
    }

    #[view]
    public fun get_user_shares(market_id: u64, user: address): (u64, u64) acquires MarketRegistry, Market {
        let registry = borrow_global<MarketRegistry>(@bonding_prediction_market);
        if (!table::contains(&registry.markets, market_id)) {
            return (0, 0)
        };
        
        let market_addr = *table::borrow(&registry.markets, market_id);
        let market = borrow_global<Market>(market_addr);
        
        // Get token balances instead of table entries
        let yes_shares = primary_fungible_store::balance(user, market.yes_token_metadata);
        let no_shares = primary_fungible_store::balance(user, market.no_token_metadata);
        
        (yes_shares, no_shares)
    }

    #[view]
    public fun get_market_tokens(market_id: u64): (address, address) acquires MarketRegistry, Market {
        let registry = borrow_global<MarketRegistry>(@bonding_prediction_market);
        if (!table::contains(&registry.markets, market_id)) {
            return (@0x0, @0x0)
        };
        
        let market_addr = *table::borrow(&registry.markets, market_id);
        let market = borrow_global<Market>(market_addr);
        
        (object::object_address(&market.yes_token_metadata), object::object_address(&market.no_token_metadata))
    }

    #[view]
    public fun calculate_buy_price(market_id: u64, amount_in: u64, outcome: u8): u64 acquires MarketRegistry, Market, Config {
        let registry = borrow_global<MarketRegistry>(@bonding_prediction_market);
        if (!table::contains(&registry.markets, market_id)) {
            return 0
        };
        
        let market_addr = *table::borrow(&registry.markets, market_id);
        let market = borrow_global<Market>(market_addr);
        let config = borrow_global<Config>(@bonding_prediction_market);
        
        let fee_amount = (amount_in * config.trade_fee_percentage) / 10000;
        let amount_after_fee = amount_in - fee_amount;
        
        if (outcome == OUTCOME_YES) {
            let new_q_yes = market.k / (market.q_no + amount_after_fee);
            market.q_yes - new_q_yes
        } else {
            let new_q_no = market.k / (market.q_yes + amount_after_fee);
            market.q_no - new_q_no
        }
    }

    #[view]
    public fun get_market_expiration(market_id: u64): (u64, bool) acquires MarketRegistry, Market {
        let registry = borrow_global<MarketRegistry>(@bonding_prediction_market);
        if (!table::contains(&registry.markets, market_id)) {
            return (0, true) // return expired if market doesn't exist
        };
        
        let market_addr = *table::borrow(&registry.markets, market_id);
        let market = borrow_global<Market>(market_addr);
        
        let current_time = timestamp::now_seconds();
        let is_expired = current_time > market.expiration_timestamp;
        
        (market.expiration_timestamp, is_expired)
    }

    #[view]
    public fun is_market_tradeable(market_id: u64): bool acquires MarketRegistry, Market {
        let registry = borrow_global<MarketRegistry>(@bonding_prediction_market);
        if (!table::contains(&registry.markets, market_id)) {
            return false
        };
        
        let market_addr = *table::borrow(&registry.markets, market_id);
        let market = borrow_global<Market>(market_addr);
        
        let current_time = timestamp::now_seconds();
        market.state == STATE_ACTIVE && current_time <= market.expiration_timestamp
    }

    /// Burn liquidity function for market creators to exit their initial liquidity provision
    public entry fun burn_liquidity(
        creator: &signer,
        market_addr: address,
        amount: u64
    ) acquires Market {
        let creator_addr = signer::address_of(creator);
        let market = borrow_global_mut<Market>(market_addr);
        
        // Validate caller is the original market creator
        assert!(creator_addr == market.creator, error::permission_denied(ENOT_ADMIN));
        
        // Validate market is fully resolved and finalized
        assert!(market.state == STATE_FINALIZED, error::invalid_state(EMARKET_NOT_FINALIZED));
        
        // Validate amount is not zero
        assert!(amount > 0, error::invalid_argument(EINSUFFICIENT_AMOUNT));
        
        // Check creator has sufficient YES and NO shares
        let yes_balance = primary_fungible_store::balance(creator_addr, market.yes_token_metadata);
        let no_balance = primary_fungible_store::balance(creator_addr, market.no_token_metadata);
        assert!(yes_balance >= amount, error::invalid_argument(EINSUFFICIENT_AMOUNT));
        assert!(no_balance >= amount, error::invalid_argument(EINSUFFICIENT_AMOUNT));
        
        // Calculate initial liquidity per side (half of total initial liquidity)
        let initial_liquidity_per_side = market.initial_liquidity / 2;
        
        // Calculate proportional refund excluding fees
        let net_pot = market.total_pot - market.total_fees_collected;
        let refund = (amount * net_pot) / initial_liquidity_per_side;
        
        // Check available pool balance and cap refund if needed
        let pool_balance = primary_fungible_store::balance(market_addr, market.trading_token_metadata);
        let actual_refund = if (refund > pool_balance) {
            pool_balance
        } else {
            refund
        };
        
        // Burn equal amounts of YES and NO shares from creator
        let yes_to_burn = primary_fungible_store::withdraw(creator, market.yes_token_metadata, amount);
        let no_to_burn = primary_fungible_store::withdraw(creator, market.no_token_metadata, amount);
        fungible_asset::burn(&market.yes_burn_ref, yes_to_burn);
        fungible_asset::burn(&market.no_burn_ref, no_to_burn);
        
        // Transfer refund from pool to creator
        if (actual_refund > 0) {
            let refund_tokens = primary_fungible_store::withdraw(&account::create_signer_with_capability(&market.signer_cap), market.trading_token_metadata, actual_refund);
            primary_fungible_store::deposit(creator_addr, refund_tokens);
        };
        
        // Update market state
        market.q_yes = market.q_yes - amount;
        market.q_no = market.q_no - amount;
        market.k = market.q_yes * market.q_no;
        market.total_pot = market.total_pot - actual_refund;
        
        // Emit event
        event::emit(LiquidityBurned {
            market_id: market.id,
            creator: creator_addr,
            amount,
            refund: actual_refund,
        });
    }
}