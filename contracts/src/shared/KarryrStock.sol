// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @title KarryrStock — demo tokenized stock (kAAPL) with raw units + multiplier (ERC-8056 style).
/// @notice display balance = raw * multiplier / 1e18. ERC-20 amounts are display units; *Raw functions are exact.
contract KarryrStock {
    string public name;
    string public symbol;
    uint8 public constant decimals = 18;

    address public immutable owner;
    address public immutable control;
    address public bridge;

    uint256 public multiplier = 1e18;
    uint64 public multiplierEpoch;
    bool public paused;

    uint256 public rawTotalSupply;
    mapping(address => uint256) public rawBalanceOf;

    /// @dev Timestamped checkpoints so destination contracts can re-verify record-date balances on this chain.
    struct Ckpt {
        uint64 time;
        uint192 raw;
    }

    mapping(address => Ckpt[]) internal _balCk;
    Ckpt[] internal _supplyCk;
    mapping(address => mapping(address => uint256)) public allowance;

    event Transfer(address indexed from, address indexed to, uint256 value);
    /// @dev `time` = origin block timestamp; the Register uses it to place the move before/after a record time.
    event RawTransfer(address indexed from, address indexed to, uint256 amountRaw, uint256 time);
    event Approval(address indexed owner, address indexed spender, uint256 value);
    event Issued(address indexed to, uint256 amountRaw, uint256 time);
    event MultiplierSet(uint64 indexed epoch, uint256 multiplier);
    event Paused(uint64 indexed epoch);
    event Resumed(uint64 indexed epoch);
    /// @notice Recovery: the actual raw balance / total supply now, for a mirror that missed events.
    event HolderSync(address indexed holder, uint256 rawBalance, uint256 time);
    event SupplySync(uint256 rawTotalSupply, uint256 time);

    error NotOwner();
    error NotControl();
    error NotBridge();
    error IsPaused();
    error BridgeAlreadySet();
    error StaleEpoch();

    constructor(string memory name_, string memory symbol_, address control_) {
        name = name_;
        symbol = symbol_;
        owner = msg.sender;
        control = control_;
    }

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    modifier onlyControl() {
        if (msg.sender != control) revert NotControl();
        _;
    }

    modifier onlyBridge() {
        if (msg.sender != bridge) revert NotBridge();
        _;
    }

    modifier whenNotPaused() {
        if (paused) revert IsPaused();
        _;
    }

    /// @notice Permissionless: emit `holder`'s actual raw balance so KarryrRegister can resynchronise after missed events.
    function syncHolder(address holder) external {
        emit HolderSync(holder, rawBalanceOf[holder], block.timestamp);
    }

    /// @notice Permissionless: emit this chain's actual raw total supply (see syncHolder).
    function syncSupply() external {
        emit SupplySync(rawTotalSupply, block.timestamp);
    }

    function setBridge(address bridge_) external onlyOwner {
        if (bridge != address(0)) revert BridgeAlreadySet();
        bridge = bridge_;
    }

    // ---- views ----
    function totalSupply() external view returns (uint256) {
        return toDisplay(rawTotalSupply);
    }

    function balanceOf(address a) external view returns (uint256) {
        return toDisplay(rawBalanceOf[a]);
    }

    /// @notice Raw balance at the end of timestamp `t` (includes every move with block.timestamp <= t).
    function rawBalanceAt(address a, uint256 t) external view returns (uint256) {
        return _at(_balCk[a], t);
    }

    function rawTotalSupplyAt(uint256 t) external view returns (uint256) {
        return _at(_supplyCk, t);
    }

    function _at(Ckpt[] storage ck, uint256 t) internal view returns (uint256) {
        uint256 lo;
        uint256 hi = ck.length;
        while (lo < hi) {
            uint256 mid = (lo + hi) / 2;
            if (ck[mid].time <= t) lo = mid + 1;
            else hi = mid;
        }
        return lo == 0 ? 0 : ck[lo - 1].raw;
    }

    function _write(Ckpt[] storage ck, uint256 v) internal {
        uint256 n = ck.length;
        if (n > 0 && ck[n - 1].time == block.timestamp) ck[n - 1].raw = uint192(v);
        else ck.push(Ckpt(uint64(block.timestamp), uint192(v)));
    }

    function toDisplay(uint256 raw) public view returns (uint256) {
        return raw * multiplier / 1e18;
    }

    function toRaw(uint256 display) public view returns (uint256) {
        return display * 1e18 / multiplier;
    }

    // ---- ERC-20 (display units) ----
    function transfer(address to, uint256 value) external returns (bool) {
        _move(msg.sender, to, toRaw(value));
        return true;
    }

    function approve(address spender, uint256 value) external returns (bool) {
        allowance[msg.sender][spender] = value;
        emit Approval(msg.sender, spender, value);
        return true;
    }

    function transferFrom(address from, address to, uint256 value) external returns (bool) {
        uint256 a = allowance[from][msg.sender];
        if (a != type(uint256).max) allowance[from][msg.sender] = a - value;
        _move(from, to, toRaw(value));
        return true;
    }

    /// @notice Exact raw transferFrom; spends allowance in display units (toDisplay(amountRaw)).
    function transferRawFrom(address from, address to, uint256 amountRaw) external returns (bool) {
        uint256 a = allowance[from][msg.sender];
        if (a != type(uint256).max) allowance[from][msg.sender] = a - toDisplay(amountRaw);
        _move(from, to, amountRaw);
        return true;
    }

    // ---- exact raw transfer ----
    function transferRaw(address to, uint256 amountRaw) external returns (bool) {
        _move(msg.sender, to, amountRaw);
        return true;
    }

    // ---- supply ----
    function issue(address to, uint256 amountRaw) external onlyOwner whenNotPaused {
        _mint(to, amountRaw);
        emit Issued(to, amountRaw, block.timestamp);
    }

    function burnRaw(address from, uint256 amountRaw) external onlyBridge whenNotPaused {
        rawBalanceOf[from] -= amountRaw;
        rawTotalSupply -= amountRaw;
        _write(_balCk[from], rawBalanceOf[from]);
        _write(_supplyCk, rawTotalSupply);
        emit Transfer(from, address(0), toDisplay(amountRaw));
        emit RawTransfer(from, address(0), amountRaw, block.timestamp);
    }

    /// @dev Not blocked by pause: in-flight bridge deliveries must always complete.
    function mintRaw(address to, uint256 amountRaw) external onlyBridge {
        _mint(to, amountRaw);
    }

    // ---- control hooks (callback path; first arg is the rvm placeholder forwarded by KarryrControl) ----
    function setMultiplier(address, uint256 newMultiplier, uint64 epoch) external onlyControl {
        if (epoch <= multiplierEpoch) revert StaleEpoch();
        multiplierEpoch = epoch;
        multiplier = newMultiplier;
        emit MultiplierSet(epoch, newMultiplier);
    }

    function setPaused(address, uint64 epoch, bool paused_) external onlyControl {
        paused = paused_;
        if (paused_) emit Paused(epoch);
        else emit Resumed(epoch);
    }

    function _mint(address to, uint256 amountRaw) internal {
        rawBalanceOf[to] += amountRaw;
        rawTotalSupply += amountRaw;
        _write(_balCk[to], rawBalanceOf[to]);
        _write(_supplyCk, rawTotalSupply);
        emit Transfer(address(0), to, toDisplay(amountRaw));
        emit RawTransfer(address(0), to, amountRaw, block.timestamp);
    }

    function _move(address from, address to, uint256 amountRaw) internal whenNotPaused {
        rawBalanceOf[from] -= amountRaw;
        rawBalanceOf[to] += amountRaw;
        _write(_balCk[from], rawBalanceOf[from]);
        _write(_balCk[to], rawBalanceOf[to]);
        emit Transfer(from, to, toDisplay(amountRaw));
        emit RawTransfer(from, to, amountRaw, block.timestamp);
    }
}
