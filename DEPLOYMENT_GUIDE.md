# Bonding Prediction Market - Testing Infrastructure

## Overview

This is a comprehensive testing setup for the Aptos Move bonding prediction market with three main components:

1. **POOLO Token** - A Move 2.2 fungible asset governance token
2. **React Frontend** - Web interface for market interaction with Petra wallet
3. **Faucet Scripts** - Token distribution utilities for testing

## Quick Start

### 1. Deploy Contracts

First, deploy the prediction market and POOLO token contracts:

```bash
# Build and test contracts
aptos move compile
aptos move test

# Deploy to testnet
aptos move publish --profile testnet
```

After deployment, note the contract addresses for configuration.

### 2. Configure Frontend

```bash
cd frontend

# Install dependencies
npm install

# Create environment configuration
cp .env.example .env

# Edit .env with your deployed contract addresses
VITE_PREDICTION_MARKET_ADDRESS=0x...
VITE_POOLO_TOKEN_ADDRESS=0x...
```

### 3. Configure Scripts

```bash
cd scripts

# Install dependencies
npm install

# Create environment configuration
cp .env.example .env

# Edit .env with your configuration
POOLO_MODULE_ADDRESS=0x...
ADMIN_PRIVATE_KEY=0x...
```

### 4. Run the System

```bash
# Start the frontend (in frontend/ directory)
npm run dev

# Run faucet (in scripts/ directory)
npm run faucet

# Or mint tokens directly
npm run mint 0x<wallet_address> 50000
```

## Detailed Setup Guide

### Prerequisites

- **Node.js 18+** and npm
- **Aptos CLI** installed and configured
- **Testnet APT** for gas fees
- **Petra Wallet** browser extension

### Contract Deployment

1. **Configure Aptos CLI Profile:**
   ```bash
   aptos init --profile testnet --network testnet
   ```

2. **Fund Your Account:**
   ```bash
   aptos account fund-with-faucet --profile testnet
   ```

3. **Deploy Contracts:**
   ```bash
   # Compile first to check for errors
   aptos move compile
   
   # Run tests to ensure functionality
   aptos move test
   
   # Deploy to testnet
   aptos move publish --profile testnet --named-addresses prediction_market=testnet
   ```

4. **Note the Deployed Addresses:**
   After successful deployment, save the contract addresses:
   - Prediction Market: `0x<your_address>::prediction_market`
   - POOLO Token: `0x<your_address>::poolo`

### Faucet Scripts Configuration

The TypeScript scripts provide token management utilities:

**Setup Steps:**

1. **Install Dependencies:**
   ```bash
   cd scripts
   npm install
   ```

2. **Environment Configuration:**
   ```bash
   cp .env.example .env
   ```
   
   Edit `.env`:
   ```env
   POOLO_MODULE_ADDRESS=0x<your_deployed_address>
   ADMIN_PRIVATE_KEY=0x<your_private_key>
   ```

### Usage Examples

#### Minting Tokens

```bash
cd scripts

# Mint 1M POOLO (default amount) to an address
npm run mint 0x123abc...

# Mint specific amount (in POOLO units)
npm run mint 0x123abc... 50000
```


#### Frontend Operations

1. **Connect Wallet**: Click "Connect Wallet" and approve Petra connection
3. **Create Market**: Fill out market creation form with question and parameters
4. **Trade Shares**: Buy/sell YES/NO shares in active markets
5. **Resolve Markets**: Market creators can set final outcomes
6. **Dispute Resolution**: Vote on disputed market outcomes

## Project Structure

```
bonding-prediction-market/
├── sources/                 # Move contracts
│   ├── prediction_market.move
│   └── poolo.move          # POOLO governance token
├── tests/                  # Move tests
├── frontend/               # React frontend
│   ├── src/
│   │   ├── components/     # React components
│   │   ├── utils/         # Database and utilities
│   │   └── config.ts      # Configuration
│   └── package.json
├── scripts/                # Token management scripts
│   ├── mintPoolo.ts       # Admin token minting
│   ├── faucetPoolo.ts     # Public token faucet
│   └── package.json
└── Move.toml              # Move package configuration
```

## Key Features

### POOLO Token (Move 2.2 Fungible Asset)
- **Supply**: 1M initial supply, 6 decimals
- **Functions**: `mint`, `burn`, `transfer`
- **Admin Controls**: Minting restricted to admin account
- **Standards**: Full Move 2.2 fungible asset compliance

### Prediction Market Contract
- **Bonding Curves**: Automated market making with price discovery
- **Governance**: POOLO token-based dispute resolution
- **Multi-Token**: USDC trading, POOLO governance/bonds
- **Time Windows**: Configurable dispute and voting periods

### React Frontend
- **Petra Wallet Integration**: Seamless wallet connection
- **Real-time Updates**: Live price and balance updates
- **Local Persistence**: IndexedDB for offline market data
- **Responsive Design**: TailwindCSS styling

### Faucet System
- **Rate Limiting**: 1 claim per 24 hours per address
- **Batch Operations**: Multiple address support
- **Interactive Mode**: Command-line interface
- **Error Handling**: Comprehensive validation and feedback

## Testing Scenarios

### Basic Flow
1. Deploy contracts and configure environment
2. Start frontend and connect Petra wallet
3. Use faucet to get POOLO tokens
4. Create a test prediction market
5. Trade shares and observe price changes
6. Resolve market or trigger dispute

### Advanced Testing
1. **Multi-user Testing**: Use multiple wallets
2. **Dispute Flow**: Create disputes and vote resolution
3. **Edge Cases**: Test invalid markets, insufficient funds
4. **Performance**: Test with multiple concurrent users

## Troubleshooting

### Common Issues

**"Module not found" errors:**
- Ensure contract addresses are correct in `.env` files
- Verify contracts are deployed successfully

**Transaction failures:**
- Check APT balance for gas fees
- Confirm wallet is connected to testnet
- Verify contract function signatures

**Faucet not working:**
- Ensure admin account has sufficient APT for gas
- Check ADMIN_PRIVATE_KEY is correctly set
- Verify POOLO contract address is correct

**Frontend connection issues:**
- Install and configure Petra wallet
- Switch Petra to testnet network
- Clear browser cache and reload

### Getting Help

1. Check contract compilation: `aptos move compile`
2. Run tests: `aptos move test`
3. Verify deployment: Check addresses on Aptos Explorer
4. Test scripts: Run faucet with `--help` flag

## Security Notes

- Never commit private keys to version control
- Use `.env` files for sensitive configuration
- Test thoroughly on testnet before mainnet
- Implement proper access controls in production
- Consider rate limiting and abuse prevention

## Network Configuration

### Testnet (Default)
- Network: Aptos Testnet
- Explorer: https://explorer.aptoslabs.com/?network=testnet
- Faucet: https://aptoslabs.com/testnet-faucet
- RPC: Handled automatically by Aptos SDK

### Mainnet (Future)
Update network configuration in:
- Frontend: `src/config.ts`
- Scripts: Environment variables
- Move.toml: Address configurations

This setup provides a complete testing environment for the bonding prediction market system with governance token integration.