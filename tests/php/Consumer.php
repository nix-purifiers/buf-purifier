<?php
require __DIR__ . '/vendor/autoload.php';
use Proof\V1\Answer;
use Proof\Common\V1\Value;
use Google\Protobuf\Timestamp;

$input = new Answer();
$input->mergeFromString(file_get_contents($argv[1]));
if ($input->getValue()->getNumber() !== 43 || $input->getObserved()->getSeconds() !== 123) {
    throw new RuntimeException("bad native wire");
}
$output = new Answer();
$output->setValue((new Value())->setNumber(42));
$output->setObserved((new Timestamp())->setSeconds(123));
file_put_contents($argv[2], $output->serializeToString());
echo "PHP read native wire43 and wrote wire42\n";
