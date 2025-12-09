// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;
interface IERC20 {
    function totalSupply() external view returns (uint256);
    function balanceOf(address account) external view returns (uint256);
    function transfer(address recipient, uint256 amount) external returns (bool);
    function allowance(address owner, address spender) external view returns (uint256);
    function approve(address spender, uint256 amount) external returns (bool);
    function transferFrom(address sender, address recipient, uint256 amount) external returns (bool);
    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner, address indexed spender, uint256 value);
}
interface IUniswapV2Factory {
    function createPair(address tokenA, address tokenB) external returns (address pair);
}
interface IUniswapV2Pair {
    function getReserves() external view returns (uint112 reserve0, uint112 reserve1, uint32 blockTimestampLast);
    function token0() external view returns (address);
    function sync() external;
    function balanceOf(address account) external view returns (uint256);
    function totalSupply() external view returns (uint256);
    function transfer(address to, uint256 amount) external returns (bool);
    function approve(address spender, uint256 amount) external returns (bool);
}
interface IUniswapV2Router02 {
    function factory() external pure returns (address);
    function WETH() external pure returns (address);
    function addLiquidityETH(
        address token,
        uint amountTokenDesired,
        uint amountTokenMin,
        uint amountETHMin,
        address to,
        uint deadline
    ) external payable returns (uint amountToken, uint amountETH, uint liquidity);
    function removeLiquidityETH(
        address token,
        uint liquidity,
        uint amountTokenMin,
        uint amountETHMin,
        address to,
        uint deadline
    ) external returns (uint amountToken, uint amountETH);
    function swapExactETHForTokens(
        uint amountOutMin,
        address[] calldata path,
        address to,
        uint deadline
    ) external payable returns (uint[] memory amounts);
    function swapExactTokensForETH(
        uint amountIn,
        uint amountOutMin,
        address[] calldata path,
        address to,
        uint deadline
    ) external returns (uint[] memory amounts);
}
abstract contract ReentrancyGuard {
    uint256 private constant _NOT_ENTERED = 1;
    uint256 private constant _ENTERED = 2;
    uint256 private _status;
    
    constructor() {
        _status = _NOT_ENTERED;
    }
    
    modifier nonReentrant() {
        require(_status != _ENTERED, "ReentrancyGuard: reentrant call");
        _status = _ENTERED;
        _;
        _status = _NOT_ENTERED;
    }
}
contract LAVA is IERC20, ReentrancyGuard {
    mapping(address => uint256) private _balances;
    mapping(address => mapping(address => uint256)) private _allowances;
    mapping(address => uint256) private _lastTxBlock;
    mapping(address => bool) public isExcludedFromLimits;
    mapping(address => bool) public isExcludedFromFees;




    uint256 public constant TOTAL_SUPPLY = 1_000_000_000 * 10**18;
    uint256 public constant TREASURY_SUPPLY = 600_000_000 * 10**18;
    uint256 public constant DEV_SUPPLY = 200_000_000 * 10**18;
    uint256 public constant MARKETING_SUPPLY = 100_000_000 * 10**18;
    uint256 public constant INITIAL_LIQUIDITY = 100_000_000 * 10**18;
    
    string public constant name = "LAVA";
    string public constant symbol = "LAVA";
    uint8 public constant decimals = 18;
    
    // Game mechanics
    uint256 public gameStartTime;
    uint256 public lastBuyTime;
    uint256 public lastBuyAmount;
    address public lastBuyer;
    uint256 public currentRound = 1;
    uint256 public currentFloor;
    uint256 public lastFloorUpdate;
    bool public gameActive = false;
    uint256 public treasuryBalance;
    uint256 public totalBurned;
    
    // Constants
    uint256 public constant RUG_TIMER = 24 hours;
    uint256 public constant HOURS_IN_FIRST_PHASE = 2160;
    uint256 public constant HOURS_IN_TAPER_PHASE = 6600;
    uint256 public constant TOTAL_HOURS_IN_TAPER = HOURS_IN_FIRST_PHASE + HOURS_IN_TAPER_PHASE;
    uint256 public constant MAX_WALLET_PERCENT = 5;
    uint256 public constant MAX_TX_PERCENT = 2;
    uint256 public constant MEV_BLOCKS = 1;
    uint256 public constant BURN_PERCENT = 20;
    uint256 public constant TREASURY_RETURN_PERCENT = 80;
    uint256 public constant REFILL_TARGET = 100_000_000 * 10**18;
    uint256 public constant BUY_ETH_TAX_BPS = 200; // 2% ETH tax on buys
    uint256 public constant SELL_ETH_TAX_BPS = 200; // 2% ETH tax on sells
    
    // Uniswap
    IUniswapV2Router02 public immutable router;
    address public immutable pair;
    
    // Wallets
    address public immutable devWallet;
    address public immutable marketingWallet;
    address public feeWallet;
    
    // State
    address public owner;
    bool public tradingEnabled = false;
    bool private inSwap = false;
    
    // Emergency
    bool public paused = false;
    
    // Events
    event GameStarted(uint256 timestamp, uint256 initialPrice);
    event FloorUpdated(uint256 newFloor);
    event VolcanicEruption(address indexed winner, uint256 ethAmount, uint256 round);
    event NewRoundStarted(uint256 round, uint256 floorPrice, uint256 liquidityRefilled);
    event TreasuryRefill(uint256 amount);
    event TaxCollected(address indexed from, uint256 ethAmount);
    event EmergencyPause(bool status);
    event MinimumBuyEnforced(address indexed buyer, uint256 amount);
    event TokensBurned(uint256 amount);
    event EthTaxCollected(address indexed user, uint256 ethAmount, bool isBuy);
    
    modifier lockTheSwap {
        inSwap = true;
        _;
        inSwap = false;
    }
    
    modifier onlyOwner {
        require(msg.sender == owner, "Not owner");
        _;
    }
    
    modifier notPaused {
        require(!paused, "Contract paused");
        _;
    }
    
    modifier mevProtection {
        require(_lastTxBlock[msg.sender] < block.number, "MEV protection");
        _;
        _lastTxBlock[msg.sender] = block.number;
    }
    
    constructor(address _marketingWallet) {
        require(_marketingWallet != address(0), "Invalid marketing wallet");
        
        owner = msg.sender;
        devWallet = msg.sender;
        marketingWallet = _marketingWallet;
        feeWallet = msg.sender;
        
        router = IUniswapV2Router02(0x1689E7B1F10000AE47eBfE339a4f69dECd19F602);
        pair = IUniswapV2Factory(router.factory()).createPair(
            address(this),
            router.WETH()
        );
        
        _balances[address(this)] = TREASURY_SUPPLY + INITIAL_LIQUIDITY;
        _balances[devWallet] = DEV_SUPPLY;
        _balances[marketingWallet] = MARKETING_SUPPLY;
        
        treasuryBalance = TREASURY_SUPPLY;
        
        emit Transfer(address(0), address(this), TREASURY_SUPPLY + INITIAL_LIQUIDITY);
        emit Transfer(address(0), devWallet, DEV_SUPPLY);
        emit Transfer(address(0), marketingWallet, MARKETING_SUPPLY);
        
        isExcludedFromLimits[owner] = true;
        isExcludedFromLimits[address(this)] = true;
        isExcludedFromLimits[devWallet] = true;
        isExcludedFromLimits[marketingWallet] = true;
        isExcludedFromLimits[feeWallet] = true;
        isExcludedFromLimits[pair] = true;
        isExcludedFromLimits[address(router)] = true;
        
        isExcludedFromFees[address(this)] = true;
        isExcludedFromFees[devWallet] = true;
        isExcludedFromFees[marketingWallet] = true;
        
        lastBuyer = address(this);
    }
    
    function totalSupply() public pure override returns (uint256) {
        return TOTAL_SUPPLY;
    }
    
    function balanceOf(address account) public view override returns (uint256) {
        return _balances[account];
    }
    
    function transfer(address recipient, uint256 amount) public override returns (bool) {
        _transfer(msg.sender, recipient, amount);
        return true;
    }
    
    function allowance(address owner_, address spender) public view override returns (uint256) {
        return _allowances[owner_][spender];
    }
    
    function approve(address spender, uint256 amount) public override returns (bool) {
        _approve(msg.sender, spender, amount);
        return true;
    }
    
    function transferFrom(address sender, address recipient, uint256 amount) public override returns (bool) {
        require(_allowances[sender][msg.sender] >= amount, "Allowance exceeded");
        _allowances[sender][msg.sender] -= amount;
        _transfer(sender, recipient, amount);
        return true;
    }
    
    function _approve(address owner_, address spender, uint256 amount) private {
        _allowances[owner_][spender] = amount;
        emit Approval(owner_, spender, amount);
    }
    
    function getFloorRate() public view returns (uint256) {
        if (!gameActive || gameStartTime == 0) return 0;
        
        uint256 hoursSinceLaunch = (block.timestamp - gameStartTime) / 24 hours;
        
        if (hoursSinceLaunch <= HOURS_IN_FIRST_PHASE) {
            return 500; // 5% per hour
        } else if (hoursSinceLaunch <= TOTAL_HOURS_IN_TAPER) {
            uint256 hoursIntoTaper = hoursSinceLaunch - HOURS_IN_FIRST_PHASE;
            uint256 reduction = (hoursIntoTaper * 400) / HOURS_IN_TAPER_PHASE;
            if (reduction > 400) reduction = 400;
            return 500 - reduction;
        } else {
            return 100; // 1% per hour
        }
    }
    
    function updateFloor() public {
        if (!gameActive || gameStartTime == 0) return;
        
        uint256 hoursSinceUpdate = (block.timestamp - lastFloorUpdate) / 24 hours;
        if (hoursSinceUpdate == 0) return;
        
        for (uint256 i = 0; i < hoursSinceUpdate; i++) {
            uint256 rate = getFloorRate();
            currentFloor = (currentFloor * (10000 + rate)) / 10000;
        }
        
        lastFloorUpdate = block.timestamp;
        emit FloorUpdated(currentFloor);
    }
    
    function getCurrentFloor() public view returns (uint256) {
        if (!gameActive || gameStartTime == 0) return 0;
        
        uint256 hoursSinceUpdate = (block.timestamp - lastFloorUpdate) / 24 hours;
        if (hoursSinceUpdate == 0) return currentFloor;
        
        uint256 tempFloor = currentFloor;
        for (uint256 i = 0; i < hoursSinceUpdate; i++) {
            uint256 rate = getFloorRate();
            tempFloor = (tempFloor * (10000 + rate)) / 10000;
        }
        
        return tempFloor;
    }
    
    function getMinimumBuy() public view returns (uint256) {
        if (pair == address(0)) return 0;
        
        (uint112 reserve0, uint112 reserve1,) = IUniswapV2Pair(pair).getReserves();
        uint256 ethReserve = address(this) < router.WETH() ? reserve1 : reserve0;
        
        uint256 poolMin = ethReserve / 100;
        uint256 absoluteMin = 0.001 ether;
        
        return poolMin > absoluteMin ? poolMin : absoluteMin;
    }
    
    function getCurrentPrice() public view returns (uint256) {
        if (pair == address(0)) return 0;
        
        // Default: current live price
        (uint112 reserve0, uint112 reserve1,) = IUniswapV2Pair(pair).getReserves();
        
        if (address(this) < router.WETH()) {
            if (reserve0 == 0) return 0;
            return (uint256(reserve1) * 10**18) / uint256(reserve0);
        } else {
            if (reserve1 == 0) return 0;
            return (uint256(reserve0) * 10**18) / uint256(reserve1);
        }
    }
    
    function simulatePriceAfterSell(uint256 tokenAmount) public view returns (uint256) {
        (uint112 reserve0, uint112 reserve1,) = IUniswapV2Pair(pair).getReserves();
        
        uint256 tokenReserve;
        uint256 ethReserve;
        
        if (address(this) < router.WETH()) {
            tokenReserve = reserve0;
            ethReserve = reserve1;
        } else {
            tokenReserve = reserve1;
            ethReserve = reserve0;
        }
        
        uint256 tokenAmountWithFee = tokenAmount * 997;
        uint256 ethOut = (ethReserve * tokenAmountWithFee) / ((tokenReserve * 1000) + tokenAmountWithFee);
        
        uint256 newTokenReserve = tokenReserve + tokenAmount;
        uint256 newEthReserve = ethReserve - ethOut;
        
        if (newTokenReserve == 0) return 0;
        return (newEthReserve * 10**18) / newTokenReserve;
    }
    
    function getETHValueOfTokens(uint256 tokenAmount) public view returns (uint256) {
        if (pair == address(0)) return 0;
        
        (uint112 reserve0, uint112 reserve1,) = IUniswapV2Pair(pair).getReserves();
        
        uint256 tokenReserve = address(this) < router.WETH() ? reserve0 : reserve1;
        uint256 ethReserve = address(this) < router.WETH() ? reserve1 : reserve0;
        
        if (tokenReserve == 0) return 0;
        return (tokenAmount * ethReserve) / tokenReserve;
    }
    
    function _transfer(address from, address to, uint256 amount) private notPaused {
        require(from != address(0), "Transfer from zero");
        require(to != address(0), "Transfer to zero");
        require(amount > 0, "Zero amount");
        require(_balances[from] >= amount, "Insufficient balance");
        
        if (!tradingEnabled) {
            require(from == owner || to == owner || from == address(this), "Trading not enabled");
        }
        
        if (inSwap || from == address(this) || to == address(this)) {
            _basicTransfer(from, to, amount);
            return;
        }
        
        if (!isExcludedFromLimits[to] && to != pair) {
            uint256 maxWallet = (TOTAL_SUPPLY * MAX_WALLET_PERCENT) / 100;
            require(_balances[to] + amount <= maxWallet, "Exceeds max wallet");
        }
        
        if (!isExcludedFromLimits[from] && !isExcludedFromLimits[to]) {
            uint256 maxTx = (TOTAL_SUPPLY * MAX_TX_PERCENT) / 100;
            require(amount <= maxTx, "Exceeds max tx");
        }
        
        if (from == pair && !isExcludedFromFees[to]) {
            uint256 ethAmount = getETHValueOfTokens(amount);
            require(ethAmount >= getMinimumBuy(), "Below minimum buy");
            emit MinimumBuyEnforced(to, ethAmount);
            
            if (gameActive && block.timestamp >= lastBuyTime + RUG_TIMER - 300) {
                require(_lastTxBlock[to] < block.number - MEV_BLOCKS, "MEV protection active");
            }
            
            if (gameActive) {
                  // Check if rug timer has expired - if so, prevent buy and require rug execution first
                require(block.timestamp < lastBuyTime + RUG_TIMER, "Rug timer expired - execute rug first");
                
                lastBuyer = to;
                lastBuyAmount = ethAmount;
                lastBuyTime = block.timestamp;
            }
            _lastTxBlock[to] = block.number;
        }
        
        if (to == pair && !isExcludedFromFees[from]) {
            require(gameActive, "Game not active");
            
            updateFloor();
            
            uint256 currentPrice = getCurrentPrice();
            uint256 floor = getCurrentFloor();
            require(currentPrice > floor, "Price at or below floor");
            
            uint256 priceAfter = simulatePriceAfterSell(amount);
            require(priceAfter >= floor, "Sell would breach floor");
        }
        
        _basicTransfer(from, to, amount);
    }
    
    
    function _basicTransfer(address from, address to, uint256 amount) private {
        _balances[from] -= amount;
        _balances[to] += amount;
        emit Transfer(from, to, amount);
    }
    
    function buyWithEth(uint256 amountOutMin, uint256 deadline) external payable nonReentrant notPaused {
        require(tradingEnabled, "Trading not enabled");
        require(msg.value > 0, "No ETH sent");
        require(msg.value >= getMinimumBuy(), "Below minimum buy");
        
        uint256 ethTax = (msg.value * BUY_ETH_TAX_BPS) / 10000;
        uint256 ethForSwap = msg.value - ethTax;
        
        (bool taxSuccess, ) = payable(feeWallet).call{value: ethTax}("");
        require(taxSuccess, "ETH tax transfer failed");
        emit EthTaxCollected(msg.sender, ethTax, true);
        emit TaxCollected(msg.sender, ethTax);
        
        address[] memory path = new address[](2);
        path[0] = router.WETH();
        path[1] = address(this);
        
        uint256[] memory amounts = router.swapExactETHForTokens{value: ethForSwap}(
            amountOutMin,
            path,
            msg.sender,
            deadline
        );
    }
    
    function sellForEth(uint256 amountIn, uint256 amountOutMin, uint256 deadline) external nonReentrant notPaused {
        require(tradingEnabled, "Trading not enabled");
        require(amountIn > 0, "No amount");
        require(balanceOf(msg.sender) >= amountIn, "Insufficient balance");
        require(gameActive, "Game not active");
        
        updateFloor();
        
        uint256 currentPrice = getCurrentPrice();
        uint256 floor = getCurrentFloor();
        require(currentPrice > floor, "Price at or below floor");
        
        uint256 priceAfter = simulatePriceAfterSell(amountIn);
        require(priceAfter >= floor, "Sell would breach floor");
        
        // PULL: Transfer tokens from user to contract (skips limits/taxes)
        require(transfer(address(this), amountIn), "Transfer to contract failed");
        
        // APPROVE: Contract approves router (now tokens are in contract)
        _approve(address(this), address(router), amountIn);
        
        address[] memory path = new address[](2);
        path[0] = address(this);
        path[1] = router.WETH();
        
        uint256[] memory amounts = router.swapExactTokensForETH(
            amountIn,
            amountOutMin,
            path,
            address(this),
            deadline
        );
        
        uint256 ethReceived = amounts[1];
        uint256 ethTax = (ethReceived * SELL_ETH_TAX_BPS) / 10000;
        uint256 ethForUser = ethReceived - ethTax;
        
        (bool taxSuccess, ) = payable(feeWallet).call{value: ethTax}("");
        require(taxSuccess, "ETH tax transfer failed");
        emit EthTaxCollected(msg.sender, ethTax, false);
        emit TaxCollected(msg.sender, ethTax);
        
        (bool userSuccess, ) = payable(msg.sender).call{value: ethForUser}("");
        require(userSuccess, "ETH to user failed");
    }
    
    function checkAndExecuteRug() external nonReentrant mevProtection notPaused lockTheSwap {
        require(tradingEnabled && gameActive, "Game not active");
        require(block.timestamp >= lastBuyTime + RUG_TIMER, "Timer not expired");
        require(lastBuyer != address(0) && lastBuyer != address(this), "No valid last buyer");
        
        address winner = lastBuyer;
        uint256 roundNumber = currentRound;
        
        currentRound++;
        gameActive = false;
        lastBuyer = address(this);
        lastBuyTime = block.timestamp;
        
        uint256 lpBalance = IUniswapV2Pair(pair).balanceOf(address(this));
        require(lpBalance > 0, "No LP tokens");
        
        uint256 lpToRemove = lpBalance / 2;
        
        IUniswapV2Pair(pair).approve(address(router), lpToRemove);
        
        try router.removeLiquidityETH(
            address(this),
            lpToRemove,
            0,
            0,
            address(this),
            block.timestamp + 300
        ) returns (uint256 lavaRemoved, uint256 ethRemoved) {
            (bool success, ) = payable(winner).call{value: ethRemoved}("");
            require(success, "ETH transfer to winner failed");
            
            uint256 toBurn = (lavaRemoved * BURN_PERCENT) / 100;
            uint256 toTreasury = (lavaRemoved * TREASURY_RETURN_PERCENT) / 100;
            
            if (toBurn > 0) {
                _balances[address(this)] -= toBurn;
                totalBurned += toBurn;
                emit Transfer(address(this), address(0), toBurn);
                emit TokensBurned(toBurn);
            }
            
            treasuryBalance += toTreasury;
            
            
            uint256 currentPrice = getCurrentPrice();

            if (currentFloor < currentPrice) {
            currentFloor = currentPrice;
            }


            uint256 liquidityRefilled = refillLiquidity();

            
            lastFloorUpdate = block.timestamp;
            gameStartTime = block.timestamp;
            gameActive = true;
            
            emit VolcanicEruption(winner, ethRemoved, roundNumber);
            emit NewRoundStarted(currentRound, currentFloor, liquidityRefilled);
        } catch {
            currentRound = roundNumber;
            gameActive = true;
            lastBuyer = winner;
            revert("Liquidity removal failed");
        }
    }
    
    function refillLiquidity() private returns (uint256) {
        (uint112 reserve0, uint112 reserve1,) = IUniswapV2Pair(pair).getReserves();
        uint256 currentLavaInPool = address(this) < router.WETH() ? reserve0 : reserve1;
        
        if (currentLavaInPool >= REFILL_TARGET) {
            return 0;
        }
        
        uint256 refillAmount = REFILL_TARGET - currentLavaInPool;
        
        if (treasuryBalance < refillAmount) {
            refillAmount = treasuryBalance;
        }
        
        if (refillAmount > 0) {
            treasuryBalance -= refillAmount;
            _basicTransfer(address(this), pair, refillAmount);
            IUniswapV2Pair(pair).sync();
            emit TreasuryRefill(refillAmount);
        }
        
        return refillAmount;
    }
    
    function startTrading() external onlyOwner {
        require(!tradingEnabled, "Already started");
        require(IUniswapV2Pair(pair).totalSupply() > 0, "Add liquidity first");
        
        tradingEnabled = true;
        gameActive = true;
        gameStartTime = block.timestamp;
        lastBuyTime = block.timestamp;
        lastFloorUpdate = block.timestamp;
        currentFloor = getCurrentPrice();
        
        emit GameStarted(block.timestamp, currentFloor);
    }
    
    function setFeeWallet(address _feeWallet) external onlyOwner {
        require(_feeWallet != address(0), "Invalid fee wallet");
        isExcludedFromLimits[feeWallet] = false;
        isExcludedFromFees[feeWallet] = false;
        feeWallet = _feeWallet;
        isExcludedFromLimits[_feeWallet] = true;
        isExcludedFromFees[_feeWallet] = true;
    }
    
    function setExcludedFromLimits(address account, bool excluded) external onlyOwner {
        isExcludedFromLimits[account] = excluded;
    }
    
    function setExcludedFromFees(address account, bool excluded) external onlyOwner {
        isExcludedFromFees[account] = excluded;
    }
    
    function emergencyPause(bool _paused) external onlyOwner {
        paused = _paused;
        emit EmergencyPause(_paused);
    }
    
    function addLiquidity(uint256 tokenAmount) external payable onlyOwner lockTheSwap {
        require(msg.value > 0, "Need ETH");
        require(!tradingEnabled, "Already trading");
        require(tokenAmount <= INITIAL_LIQUIDITY, "Exceeds initial liquidity allocation");
        require(tokenAmount <= _balances[address(this)] - treasuryBalance, "Insufficient non-treasury balance");
        
        _approve(address(this), address(router), tokenAmount);
        
        router.addLiquidityETH{value: msg.value}(
            address(this),
            tokenAmount,
            0,
            0,
            address(this),
            block.timestamp + 300
        );
    }
    
    function rescueTokens(address token, uint256 amount) external onlyOwner {
        require(token != address(this), "Cannot rescue LAVA");
        require(token != pair, "Cannot rescue LP tokens");
        IERC20(token).transfer(owner, amount);
    }
    
    function rescueETH() external onlyOwner {
        require(address(this).balance > 0, "No ETH to rescue");
        (bool success, ) = payable(owner).call{value: address(this).balance}("");
        require(success, "ETH rescue failed");
    }
    
    function getGameStats() external view returns (
        uint256 round,
        uint256 currentPrice,
        uint256 floorPrice,
        uint256 timeToRug,
        address currentLeader,
        uint256 prizePool,
        uint256 treasuryRemaining,
        uint256 totalBurnedTokens,
        uint256 currentFloorRate
    ) {
        round = currentRound;
        currentPrice = getCurrentPrice();
        floorPrice = getCurrentFloor();
        timeToRug = lastBuyTime + RUG_TIMER > block.timestamp ?
            lastBuyTime + RUG_TIMER - block.timestamp : 0;
        currentLeader = lastBuyer;
        
        (uint112 reserve0, uint112 reserve1,) = IUniswapV2Pair(pair).getReserves();
        uint256 ethInPool = address(this) < router.WETH() ? reserve1 : reserve0;
        prizePool = ethInPool / 2;
        
        treasuryRemaining = treasuryBalance;
        totalBurnedTokens = totalBurned;
        currentFloorRate = getFloorRate();
    }
    
    receive() external payable {}
}
