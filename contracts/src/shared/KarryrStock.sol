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
    mapping(address => mapping(address => uint256)) public allowance;

    event Transfer(address indexed from, address indexed to, uint256 value);
    event RawTransfer(address indexed from, address indexed to, uint256 amountRaw);
    event Approval(address indexed owner, address indexed spender, uint256 value);
    event Issued(address indexed to, uint256 amountRaw);
    event MultiplierSet(uint64 indexed epoch, uint256 multiplier);
    event Paused(uint64 indexed epoch);
    event Resumed(uint64 indexed epoch);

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

    // ---- exact raw transfer ----
    function transferRaw(address to, uint256 amountRaw) external returns (bool) {
        _move(msg.sender, to, amountRaw);
        return true;
    }

    // ---- supply ----
    function issue(address to, uint256 amountRaw) external onlyOwner whenNotPaused {
        _mint(to, amountRaw);
        emit Issued(to, amountRaw);
    }

    function burnRaw(address from, uint256 amountRaw) external onlyBridge whenNotPaused {
        rawBalanceOf[from] -= amountRaw;
        rawTotalSupply -= amountRaw;
        emit Transfer(from, address(0), toDisplay(amountRaw));
        emit RawTransfer(from, address(0), amountRaw);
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
        emit Transfer(address(0), to, toDisplay(amountRaw));
        emit RawTransfer(address(0), to, amountRaw);
    }

    function _move(address from, address to, uint256 amountRaw) internal whenNotPaused {
        rawBalanceOf[from] -= amountRaw;
        rawBalanceOf[to] += amountRaw;
        emit Transfer(from, to, toDisplay(amountRaw));
        emit RawTransfer(from, to, amountRaw);
    }
}
