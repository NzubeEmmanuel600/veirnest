#[starknet::contract]
mod VernToken {
    use starknet::ContractAddress;
    use starknet::get_block_timestamp;
    use openzeppelin::token::erc20::ERC20;
    use openzeppelin::access::ownable::Ownable;
    use openzeppelin::security::pausable::Pausable;
    use openzeppelin::security::reentrancy_guard::ReentrancyGuard;
    use openzeppelin::utils::math::u256_math;

    #[storage]
    struct Storage {
        // Base ERC20 storage
        erc20: ERC20::Storage,
        ownable: Ownable::Storage,
        pausable: Pausable::Storage,
        reentrancy_guard: ReentrancyGuard::Storage,
        
        // Vern-specific storage
        locked_supply: u256,
        emitted_total: u256,
        emissions_contract: ContractAddress,
        is_transfer_pausable: bool,
        blacklist: LegacyMap<ContractAddress, bool>,
    }

    #[event]
    #[derive(Drop, starknet::Event)]
    enum Event {
        // ERC20 events
        Transfer: ERC20::Transfer,
        Approval: ERC20::Approval,
        
        // Ownable events
        OwnershipTransferred: Ownable::OwnershipTransferred,
        
        // Pausable events
        Paused: Pausable::Paused,
        Unpaused: Pausable::Unpaused,
        
        // Vern events
        LockedSupplyMinted: LockedSupplyMinted,
        BlacklistUpdated: BlacklistUpdated,
    }

    #[derive(Drop, starknet::Event)]
    struct LockedSupplyMinted {
        amount: u256,
        to: ContractAddress,
        timestamp: u64,
    }

    #[derive(Drop, starknet::Event)]
    struct BlacklistUpdated {
        account: ContractAddress,
        is_blacklisted: bool,
    }

    #[constructor]
    fn constructor(
        ref self: ContractState,
        super_admin: ContractAddress,
        admins: Array<ContractAddress>,
        dao_treasury: ContractAddress,
        community_airdrop: ContractAddress,
        agent_pool: ContractAddress,
        utility_pool_vault: ContractAddress,
        emissions_contract: ContractAddress,
        transfer_pausable: bool
    ) {
        let name = 'Vern';
        let symbol = 'VERN';
        let decimals = 18_u8;
        
        // Initialize ERC20
        ERC20::InternalImpl::initializer(ref self.erc20, name, symbol, decimals);
        Ownable::InternalImpl::initializer(ref self.ownable, super_admin);
        Pausable::InternalImpl::initializer(ref self.pausable);
        ReentrancyGuard::InternalImpl::initializer(ref self.reentrancy_guard);
        
        self.locked_supply.write(256000000000000000000000000_u256); // 256M * 1e18
        self.emitted_total.write(0_u256);
        self.emissions_contract.write(emissions_contract);
        self.is_transfer_pausable.write(transfer_pausable);
        
        // Mint allocations
        let admin_amount = 10240000000000000000000000_u256; // 10.24M * 1e18
        for i in 0..admins.len() {
            ERC20::InternalImpl::_mint(ref self.erc20, admins[i], admin_amount);
        }
        
        ERC20::InternalImpl::_mint(ref self.erc20, community_airdrop, 76800000000000000000000000_u256);
        ERC20::InternalImpl::_mint(ref self.erc20, agent_pool, 51200000000000000000000000_u256);
        ERC20::InternalImpl::_mint(ref self.erc20, utility_pool_vault, 51200000000000000000000000_u256);
        ERC20::InternalImpl::_mint(ref self.erc20, dao_treasury, 25600000000000000000000000_u256);
    }

    #[external(v0)]
    fn mint_locked_supply(ref self: ContractState, amount: u256, to: ContractAddress) {
        self.only_emissions_contract();
        self.reentrancy_guard._non_reentrant();
        
        let locked = self.locked_supply.read();
        let emitted = self.emitted_total.read();
        
        assert(amount <= locked - emitted, 'Amount exceeds available locked supply');
        
        self.emitted_total.write(emitted + amount);
        ERC20::InternalImpl::_mint(ref self.erc20, to, amount);
        
        self.emit(LockedSupplyMinted { amount, to, timestamp: get_block_timestamp() });
    }

    #[external(v0)]
    fn transfer(ref self: ContractState, recipient: ContractAddress, amount: u256) -> bool {
        self.when_not_paused();
        self.not_blacklisted();
        ERC20::ERC20Impl::transfer(self, recipient, amount)
    }

    #[external(v0)]
    fn transfer_from(ref self: ContractState, sender: ContractAddress, recipient: ContractAddress, amount: u256) -> bool {
        self.when_not_paused();
        self.not_blacklisted();
        ERC20::ERC20Impl::transfer_from(self, sender, recipient, amount)
    }

    #[external(v0)]
    fn pause(ref self: ContractState) {
        self.only_owner();
        Pausable::InternalImpl::_pause(ref self.pausable);
    }

    #[external(v0)]
    fn unpause(ref self: ContractState) {
        self.only_owner();
        Pausable::InternalImpl::_unpause(ref self.pausable);
    }

    #[external(v0)]
    fn update_blacklist(ref self: ContractState, account: ContractAddress, is_blacklisted: bool) {
        self.only_owner();
        self.blacklist.write(account, is_blacklisted);
        self.emit(BlacklistUpdated { account, is_blacklisted });
    }

    #[external(v0)]
    fn locked_remaining(self: @ContractState) -> u256 {
        self.locked_supply.read() - self.emitted_total.read()
    }

    #[external(v0)]
    fn emitted_total(self: @ContractState) -> u256 {
        self.emitted_total.read()
    }

    // Internal functions
    #[generate_trait]
    impl InternalImpl of InternalTrait {
        fn only_emissions_contract(ref self: ContractState) {
            let caller = get_caller_address();
            assert(caller == self.emissions_contract.read(), 'Caller not emissions contract');
        }

        fn when_not_paused(ref self: ContractState) {
            if self.is_transfer_pausable.read() {
                Pausable::InternalImpl::_require_not_paused(ref self.pausable);
            }
        }

        fn not_blacklisted(ref self: ContractState) {
            let caller = get_caller_address();
            assert(!self.blacklist.read(caller), 'Caller is blacklisted');
        }

        fn only_owner(ref self: ContractState) {
            Ownable::OwnableImpl::owner(self);
        }
    }
}