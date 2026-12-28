// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title ClothingEscrow
/// @notice Escrow for second-hand clothing sales in the Second-hand Clothing
///         Online Superstore. The buyer locks payment in this contract; funds
///         are released to the seller only after delivery is confirmed, or
///         refunded to the buyer if a dispute is resolved in the buyer's favour.
///
/// @dev 2-of-3 concept mapping (from the project's Bitcoin 2-of-3 multisig design):
///      In the Bitcoin design the escrow address needs 2 of 3 keys
///      (buyer, seller, arbiter) to spend. This EVM contract maps the same
///      rule onto votes instead of keys:
///        - Normal path: buyer confirms delivery (vote 1) + seller calls
///          release (vote 2)  => 2 of 3, funds go to the seller.
///          (If the buyer confirms, release() may also be triggered by the
///          arbiter as the second vote, so a disappearing seller cannot
///          block a completed sale.)
///        - Dispute path: buyer or seller opens a dispute; the arbiter
///          resolves it. Arbiter + the winning party = 2 of 3 votes:
///          resolveDispute(orderId, true)  releases to the seller,
///          resolveDispute(orderId, false) refunds the buyer.
///        - No single party can move the funds alone: the buyer cannot take
///          the money back after paying, the seller cannot take it before
///          delivery, and the arbiter cannot take it at all (only direct it
///          to buyer or seller).
///      This is a testnet teaching contract: no fees, no upgradeability,
///      native currency (test ETH) only. Do NOT use on mainnet as-is.
contract ClothingEscrow {
    enum State {
        Created,    // order created, not yet paid
        Paid,       // buyer funds locked in escrow
        Delivered,  // buyer confirmed receipt (buyer vote cast)
        Released,   // funds sent to seller (final)
        Disputed,   // dispute open, waiting for arbiter
        Refunded    // funds returned to buyer (final)
    }

    struct Order {
        uint256 listingId;  // ClothingPassport tokenId of the garment
        address buyer;
        address seller;
        uint256 priceWei;
        State state;
        bool buyerConfirmed;
    }

    /// @notice Neutral third key holder (platform / mediator).
    address public immutable arbiter;

    uint256 public nextOrderId = 1;
    mapping(uint256 => Order) private _orders;

    event OrderCreated(uint256 indexed orderId, uint256 indexed listingId, address indexed buyer, address seller, uint256 priceWei);
    event Paid(uint256 indexed orderId, address indexed buyer, uint256 amountWei);
    event DeliveryConfirmed(uint256 indexed orderId, address indexed buyer);
    event Released(uint256 indexed orderId, address indexed seller, uint256 amountWei);
    event Disputed(uint256 indexed orderId, address indexed openedBy);
    event DisputeResolved(uint256 indexed orderId, bool releasedToSeller);
    event Refunded(uint256 indexed orderId, address indexed buyer, uint256 amountWei);

    modifier onlyArbiter() {
        require(msg.sender == arbiter, "only arbiter");
        _;
    }

    constructor(address arbiter_) {
        require(arbiter_ != address(0), "arbiter required");
        arbiter = arbiter_;
    }

    /// @notice Buyer creates an order for a listed garment.
    /// @dev Callable with value: if msg.value == priceWei the order is paid
    ///      in the same transaction; if msg.value == 0 the buyer pays later
    ///      via pay(). Any other value reverts.
    /// @param listingId ClothingPassport tokenId being bought.
    /// @param seller Seller address (current passport owner).
    /// @param priceWei Agreed price in wei.
    /// @return orderId The new order id.
    function createOrder(uint256 listingId, address seller, uint256 priceWei)
        external
        payable
        returns (uint256 orderId)
    {
        require(seller != address(0), "seller required");
        require(seller != msg.sender, "buyer cannot be seller");
        require(priceWei > 0, "price required");
        require(msg.value == 0 || msg.value == priceWei, "pay exact price or zero");

        orderId = nextOrderId++;
        _orders[orderId] = Order({
            listingId: listingId,
            buyer: msg.sender,
            seller: seller,
            priceWei: priceWei,
            state: msg.value == priceWei ? State.Paid : State.Created,
            buyerConfirmed: false
        });
        emit OrderCreated(orderId, listingId, msg.sender, seller, priceWei);
        if (msg.value == priceWei) {
            emit Paid(orderId, msg.sender, msg.value);
        }
    }

    /// @notice Buyer locks the exact price into escrow (MetaMask signs this).
    function pay(uint256 orderId) external payable {
        Order storage o = _orders[orderId];
        require(o.buyer != address(0), "order does not exist");
        require(msg.sender == o.buyer, "only buyer");
        require(o.state == State.Created, "not awaiting payment");
        require(msg.value == o.priceWei, "pay exact price");
        o.state = State.Paid;
        emit Paid(orderId, msg.sender, msg.value);
    }

    /// @notice Buyer confirms the garment arrived and matches the passport
    ///         photos. This is the buyer's vote in the 2-of-3 rule.
    function confirmDelivery(uint256 orderId) external {
        Order storage o = _orders[orderId];
        require(msg.sender == o.buyer, "only buyer");
        require(o.state == State.Paid, "not in paid state");
        o.buyerConfirmed = true;
        o.state = State.Delivered;
        emit DeliveryConfirmed(orderId, msg.sender);
    }

    /// @notice Release escrowed funds to the seller.
    /// @dev Second vote: seller (normal) or arbiter (if seller is absent),
    ///      and only after the buyer confirmed delivery. Buyer + seller, or
    ///      buyer + arbiter = 2 of 3.
    function release(uint256 orderId) external {
        Order storage o = _orders[orderId];
        require(o.state == State.Delivered && o.buyerConfirmed, "delivery not confirmed");
        require(msg.sender == o.seller || msg.sender == arbiter, "only seller or arbiter");
        o.state = State.Released;
        emit Released(orderId, o.seller, o.priceWei);
        (bool ok, ) = o.seller.call{value: o.priceWei}("");
        require(ok, "transfer failed");
    }

    /// @notice Buyer or seller opens a dispute while funds are locked.
    function openDispute(uint256 orderId) external {
        Order storage o = _orders[orderId];
        require(msg.sender == o.buyer || msg.sender == o.seller, "only buyer or seller");
        require(o.state == State.Paid || o.state == State.Delivered, "cannot dispute now");
        o.state = State.Disputed;
        emit Disputed(orderId, msg.sender);
    }

    /// @notice Arbiter resolves a dispute: true = release to seller,
    ///         false = refund buyer. Arbiter + winning party = 2 of 3.
    function resolveDispute(uint256 orderId, bool releaseToSeller) external onlyArbiter {
        Order storage o = _orders[orderId];
        require(o.state == State.Disputed, "not disputed");
        emit DisputeResolved(orderId, releaseToSeller);
        if (releaseToSeller) {
            o.state = State.Released;
            emit Released(orderId, o.seller, o.priceWei);
            (bool ok, ) = o.seller.call{value: o.priceWei}("");
            require(ok, "transfer failed");
        } else {
            o.state = State.Refunded;
            emit Refunded(orderId, o.buyer, o.priceWei);
            (bool ok, ) = o.buyer.call{value: o.priceWei}("");
            require(ok, "transfer failed");
        }
    }

    /// @notice Refund the buyer.
    /// @dev Allowed when: (a) seller voluntarily refunds a paid order, or
    ///      (b) arbiter refunds after a dispute was resolved for the buyer
    ///      is handled inside resolveDispute(); here the arbiter may refund
    ///      a disputed order directly. Buyer alone can never refund.
    function refund(uint256 orderId) external {
        Order storage o = _orders[orderId];
        require(o.state == State.Paid || o.state == State.Disputed, "cannot refund now");
        require(
            msg.sender == o.seller || (msg.sender == arbiter && o.state == State.Disputed),
            "only seller, or arbiter in dispute"
        );
        o.state = State.Refunded;
        emit Refunded(orderId, o.buyer, o.priceWei);
        (bool ok, ) = o.buyer.call{value: o.priceWei}("");
        require(ok, "transfer failed");
    }

    /// @notice Read an order (for the web page / The Graph indexing).
    function getOrder(uint256 orderId)
        external
        view
        returns (
            uint256 listingId,
            address buyer,
            address seller,
            uint256 priceWei,
            State state,
            bool buyerConfirmed
        )
    {
        Order storage o = _orders[orderId];
        require(o.buyer != address(0), "order does not exist");
        return (o.listingId, o.buyer, o.seller, o.priceWei, o.state, o.buyerConfirmed);
    }
}
